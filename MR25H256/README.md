# MR25H256: Everspin MR25H256A (32K × 8 SPI MRAM) driver + test pattern IP

## Amaç
CPU'suz FADEC sisteminin (Microchip PolarFire) SPI tarafında, karttaki MR25H256A seri MRAM için iki IP:
1. **`mr25h256_drv`**: generic bellek erişim driver'ı (READ / WRITE / RDSR / WRSR). Belleğin nasıl
   kullanıldığını bilmez. INIT'i (tPU, WAKE, varlık testi) ve WRITE/WRSR etrafındaki WREN/WRDI'yi kendisi
   yapar. Ortak SPI master core `common/rtl/async/spi_exec` ile çalışır (`mr25h256_top`).
2. **`mr25h256_test_pattern`**: driver'ın önüne takılan kart test IP'si. Bölgeyi pattern'lerle yazar, okur,
   karşılaştırır, sonunda CLEAR_VALUE ile temizler. `mr25h256_test_top` ikisini birleştirir.

MRAM'de kalıcı bir şey saklanmaz. Datasheet'te erase / fabrika ayarı komutu yok (s.6 Tbl 2), fabrika
içeriği tanımsız; yalnız status register fabrikada 0x00 (s.6). "Default'a döndürmek" = bölgeye CLEAR_VALUE
(0x00) yazıp geri okuyarak doğrulamak.

Datasheet: `docs/datasheet/MR25H256_MR25H256A_Datasheet.pdf` (Rev. 1.5, 3/2018). Analiz, onaylı kararlar,
açık sorular: `docs/ANALIZ.md`. Blok diyagram: `docs/mr25h256_blok_diyagram.drawio` (7 sayfa,
`python3 -I docs/gen_drawio.py` ile üretilir). Sunum notları: `docs/KONUSMA_NOTLARI.md`.

## Dosyalar
| Dosya | İçerik |
|---|---|
| `rtl/mr25h256_drv.vhd` | Driver: control FSM (INIT, işlem paket dizileri, hata), packer, SDO besleyici, SDI alıcı, tPU / tRDP / ilerleme / stall sayaçları |
| `rtl/mr25h256_top.vhd` | Driver + `spi_exec` + `p_core_resetn`; gnt = '1', sdi_data_ready = sync_ready = '1', WP/HOLD = '1' |
| `rtl/mr25h256_test_pattern.vhd` | Test IP: P0 status kontrolü, geçiş listesi, generator (0x55/0xAA/ADDR/LFSR/CLR), karşılaştırıcı, bypass mux |
| `rtl/mr25h256_test_top.vhd` | Test IP + `mr25h256_top` (kart test top'u) |
| `tb/mr25h256_model.v` | MR25H256 modeli: protokol, status / koruma (Tbl 3–5), uyku, kötümser WEL, AC timing kontrolleri, test kancaları |
| `tb/tb_mr25h256_drv.v` | Driver testleri T01–T25 (+ T26 SDI_DELAY alt kümesi) |
| `tb/tb_mr25h256_test.v` | Test IP testleri T30–T46 (+ T31b); TB kendi referansıyla c_pass/c_fail/first_fail hesaplar |
| `sim/run_mr25h256_drv_vhdl.sh` | GHDL synth → Icarus. `[T_V] [SDI_DELAY] [SUBSET] [RTL_DIR]`, `NEG=1` |
| `sim/run_mr25h256_test_vhdl.sh` | GHDL synth → Icarus. `[T_V] [SDI_DELAY] [RTL_DIR]`, `NEG=1` |
| `sim/run_flop_check.sh`, `sim/check_flops.py` | Netlist flop yapısı + WP/HOLD sabit '1'. `[RTL] [DW] [TOP]` |
| `sim/run_drv_mutation.sh`, `sim/run_test_mutation.sh` | Mutation (driver 13 + N1, test IP 11 + TN1) |
| `sim/run_questa_*.do` | Questa akışları (VHDL kaynak doğrudan; bu ortamda koşulmadı) |
| `sim/SONUCLAR.txt`, `sim/log/` | Sonuçlar, SHA-256 kontrol çıktısı |
| `docs/ANALIZ.md`, `docs/analiz/` | Datasheet analizi, paket zamanlama ölçümü, süre hesabı |

## Mimari
```
 sistem / sequencer ──> mr25h256_test_pattern ──mem_*──> mr25h256_drv ──cmd/sdo/sdi/sync──> spi_exec ──> MR25H256A
         (bypass, ext_*) <═══ bypass mux (yalnız test IDLE) ═══>        core_rst ─> p_core_resetn ─> core resetn
```
- 100 MHz tek clock, async aktif-düşük `rst_n` (reset synchronizer'dan). Async reset olarak yalnız `rst_n`;
  core'un reset'i `p_core_resetn` flop'undan. Netlist'te reset'siz flop yok.
- Bir **paket** = bir CS çevrimi = bir SPI komutu (kendi SYNC id'si):
  `CONFIG clk_div → CONFIG mode (Mode 0) → CONFIG word_length (8) → CS aktif → TRANSFER başlık →
  [TRANSFER veri, ≤ 256 kelimelik parçalar, aynı CS] → CS pasif → SYNC id`.

## Arayüz: `mr25h256_top` (driver)
| Port | Yön | Genişlik | Açıklama |
|---|---|---|---|
| clk, rst_n | in | 1 | 100 MHz; async aktif-düşük reset |
| start | in | 1 | busy = 0 iken işlem başlar; op/addr/len/sr_wdata bu clock'ta latch'lenir. busy iken yok sayılır |
| op | in | 2 | 00 READ, 01 WRITE, 10 RDSR, 11 WRSR |
| addr | in | 15 | READ/WRITE başlangıç adresi (A14..A0; A15 = 0 gönderilir) |
| len | in | 16 | 1..32768 byte; RDSR/WRSR'de yok sayılır |
| wr_data | in | 8 | WRITE verisi |
| wr_valid / wr_ready | in / out | 1 | byte, wr_valid = wr_ready = 1 clock'unda alınır; driver yalnız WRITE paketinde ve tam len byte için ister |
| rd_data | out | 8 | READ verisi |
| rd_valid / rd_last | out | 1 | byte başına 1 clk; rd_last son byte ile. Tüketici her byte'ı kabul eder (ready yok) |
| sr_wdata / sr_rdata | in / out | 8 | WRSR verisi / son başarılı RDSR değeri (INIT dahil), reset 0x00 |
| ready | out | 1 | INIT başarılı |
| busy / done | out | 1 | IDLE dışı / kabul edilen her start'ın sonunda 1 clk (hatalı dahil) |
| err / err_code | out | 1 / 4 | sticky, yeni start ile temizlenir (hata kodları aşağıda) |
| spi_cs_n, spi_sclk, spi_mosi | out | 1 | CS (kartta pull-up), SCK, SI |
| spi_miso | in | 1 | SO |
| spi_wp_n, spi_hold_n | out | 1 | sabit '1' (reset anından itibaren, flop yok; kartta pull-up) |

| Generic | Varsayılan | Not |
|---|---|---|
| CLKS_PER_US | 100 | 100 MHz |
| CLK_DIV | 2 | SCLK 16,67 MHz (≤ 40 MHz, s.17) |
| CS_T | 1 | tCSS 120 ns, tCSH 100/70 ns (CS_T = 0'da tCSH(SCK↓) marjı 0) |
| DATA_WIDTH | 8 | core kelime genişliği; word_length her zaman 8 |
| SDI_DELAY | 0 | MISO örnekleme SCK↓ + 40 ns (+10 ns/adım); tV + kart için 30 ns bütçe |
| TPU_US | 400 | s.16 tPU; rst_n kalkışından sayılır (K-1) |
| DO_WAKE | true | INIT'te WAKE + tRDP (s.12) |
| TRDP_US | 400 | s.18 tRDP; bağımsız sayaç |
| PROG_TO_CLKS | 1000 | 10 µs ilerleme timeout'u |
| WR_STALL_CLKS | 100000 | 1 ms wr_valid bekleme sınırı |
| CORE_RST_CLKS | 4 | yapısal hata sonrası core_rst |

## Arayüz: `mr25h256_test_top` (test IP + driver)
| Port | Yön | Genişlik | Açıklama |
|---|---|---|---|
| clk, rst_n | in | 1 | |
| start | in | 1 | test IDLE ve driver boşta iken koşu başlar (power-up'ta otomatik değil); busy iken yok sayılır |
| stop | in | 1 | o anki driver işlemi biter, test durur: test_err 4 |
| mode | in | 2 | 00 FULL, 01 WRITE_ONLY, 10 CHECK_CLEAR, 11 geçersiz |
| pattern_sel | in | 3 | 000 ALL, 001 0x55, 010 0xAA, 011 ADDR, 100 LFSR, diğer geçersiz |
| seed | in | 16 | LFSR seed (0 → 0xACE1) |
| start_addr / len | in | 15 / 16 | bölge (USE_CFG_PORTS = true); false ise DEF_START_ADDR / DEF_LEN |
| c_pass / c_fail | out | CNT_W | karşılaştırılan byte sayıları (doyumlu, start'ta 0); pattern okumaları + temizleme doğrulaması |
| test_result | out | 1 | 1 ancak done, c_fail = 0, test_err = 0. Reset ve start'ta 0 |
| busy / done | out | 1 | koşu sürüyor / koşu sonunda 1 clk |
| phase | out | 3 | 0 IDLE, 1 P0, 2 PATTERN_WRITE, 3 PATTERN_CHECK, 4 CLEAR_WRITE, 5 CLEAR_CHECK, 6 DONE_OK, 7 FAIL/ERR/STOPPED |
| pat_cur | out | 3 | o anki pattern (pattern_sel kodlaması; 101 = CLEAR_VALUE) |
| test_err / drv_err_code | out | 4 / 4 | test hata kodu / driver'ın kodu (test_err 3'te) |
| first_fail_addr / exp / act | out | 15 / 8 / 8 | koşunun ilk uyuşmazlığı (yoksa 0) |
| bypass | in | 1 | test IDLE iken 1 → driver ext_* portlarına bağlanır (yalnız IDLE ve driver boştayken güncellenir) |
| ext_start, ext_op, ext_addr, ext_len, ext_wr_data, ext_wr_valid, ext_sr_wdata | in | | driver sistem tarafı girişleri (bypass) |
| ext_wr_ready, ext_rd_data, ext_rd_valid, ext_rd_last, ext_sr_rdata, ext_ready, ext_busy, ext_done, ext_err, ext_err_code | out | | driver sistem tarafı çıkışları (bypass yokken 0) |
| spi_* | | | `mr25h256_top` ile aynı |

| Generic (test IP) | Varsayılan | Not |
|---|---|---|
| CNT_W | 32 | FULL ALL 32 KB'da c_pass = 163 840 (18 bit) |
| USE_CFG_PORTS | false | false: DEF_START_ADDR / DEF_LEN |
| DEF_START_ADDR / DEF_LEN | 0 / 32768 | bütün bellek (K-7: korunacak veri yok) |
| BURST | 256 | driver işlemi başına byte (1..32768) |
| CLEAR_VALUE | x"00" | temizleme değeri |
| STATUS_FIX | false | true: status ≠ 0 ise WRSR 0x00 + doğrula |
| HAS_BYPASS | true | ext_* pass-through |
Driver generic'leri test_top'a aynen geçer.

## INIT akışı (driver)
Reset, yapısal hata ve NO_DEVICE sonrasındaki ilk start'ta, istenen işlemden önce:
1. **tPU** (TPU_US, rst_n'den serbest sayar) ve önceki WAKE'ten **tRDP** dolana kadar bekle; CS düşmez (s.16).
2. **WAKE** (ABh), sonra CS high iken **tRDP** (s.12, s.18). Önceki oturum çipi uykuda bıraktıysa kurtarır.
3. **Varlık testi**: WREN → RDSR1 → WRDI → RDSR2 (dört paket her zaman gider). RDSR1.WEL = 1, RDSR2.WEL = 0
   ve RDSR1 xor RDSR2 = 0x02 değilse NO_DEVICE (kod 2). Kalıcı hiçbir şey değişmez.
4. `ready = 1`; istenen işlem aynı busy aralığında yürür (tek done).

READ/WRITE aralık kontrolü INIT'ten önce yapılır: len = 0 veya addr + len > 32768 → CFG_RANGE, SPI yok.

## Paketler ve süreler
Komutlar: `2002 2100 2208 11FE` | başlık `0100` (opcode) / `0101` (WRSR) / `0102` (opcode + adres) |
veri `02xx` (oku) / `01xx` (yaz) | `11FF 30id`. Opcode'lar (s.6 Tbl 2): WREN 06, WRDI 04, RDSR 05,
WRSR 01, READ 03, WRITE 02, WAKE AB (SLEEP kullanılmaz).

| İşlem | Paketler | Süre (start → done, simülasyon) |
|---|---|---|
| RDSR | RDSR | 1,35 µs |
| WRSR | WREN, WRSR, WRDI | 3,02 µs |
| READ N | READ (başlık + ⌈N/256⌉ veri TRANSFER'i) | 2,29 + 0,48·(N−1) + 0,02·(⌈N/256⌉−1) µs; 256: 124,72 µs; 32768: 15 733 µs |
| WRITE N | WREN, WRITE, WRDI | READ + 1,7 µs; 4096: 1 970 µs; 32768: 15 734,7 µs |
| INIT (reset sonrası) | tPU, WAKE, tRDP, WREN, RDSR, WRDI, RDSR | ~806 µs (INIT + RDSR: 806,55 µs) |
| INIT (yapısal hata sonrası) | WAKE, tRDP, 4 paket | ~405 µs |

Yazma verisi gecikirse SCLK byte sınırında durur (s.5 "clock can be stopped at any time").

## Test pattern akışı ve modlar
- **P0**: RDSR (driver gerekirse INIT yapar). Status ≠ 0x00 ise (BP/SRWD değişmiş: yazmalar sessizce yok
  sayılırdı, s.7 Tbl 4–5): STATUS_FIX = false → test_err 1, hiç yazma yok; true → WRSR 0x00 + RDSR,
  tutmazsa test_err 2. WP sürekli 1 olduğundan SRWD = 1 iken de çalışır.
- **Geçişler** (Y yaz, O oku; her geçiş bölgenin tamamı, BURST'lere bölünmüş):

| mode | pattern_sel = ALL | tek pattern p |
|---|---|---|
| FULL | 55Y 55O AAY AAO ADDRY ADDRO LFSRY LFSRO CLRY CLRO | pY pO CLRY CLRO |
| WRITE_ONLY | ADDRY | pY |
| CHECK_CLEAR | ADDRO CLRY CLRO | pO CLRY CLRO |

- **Pattern'ler**: 0x55 / 0xAA (komşu bit kısa devresi); ADDR = addr[7:0] xor (0 & addr[14:8]) (adres
  hatası, sarma, aliasing); LFSR: x^16+x^14+x^13+x^11+1, bit = s0^s2^s3^s5, s ← bit & s[15:1], byte başına
  8 adım, i. byte = s(i+1)[7:0], seed 0 → 0xACE1 (ilk byte'lar AC 22 47 37 C4 9D); bölge başından sayılır,
  BURST'te kesilmez; CLR = CLEAR_VALUE.
- **Süreler** (32 KB, BURST 256): FULL ALL **161,536 ms** (INIT dahil, ölçüldü); tek pattern FULL ~65 ms;
  WRITE_ONLY ~17 ms; CHECK_CLEAR ~49 ms (ANALIZ.md D.3 hesabı).

## Kartta kalıcılık testi (adım adım)
Amaç: MRAM'in yazılan veriyi güç kesintisinde koruduğunu göstermek. Varsayılan bölge bütün bellek.
1. Kart açık, FPGA reset kalkmış. `bypass = 0`, `stop = 0`.
2. `mode = 01` (WRITE_ONLY), `pattern_sel = 011` (ADDR) ya da `100` (LFSR; seed'i not et), `start` pulse.
3. `done` bekle: **test_result = 1**, test_err = 0, phase = 6, c_pass = c_fail = 0 (yalnız yazıldı).
   test_err ≠ 0 ise dur: 1 = status değişmiş, 3 = driver hatası (drv_err_code'a bak).
4. Kartın (MRAM'in) gücünü kes, en az birkaç saniye bekle, aç. FPGA yeniden yüklenip reset kalksın
   (driver ilk start'ta tPU + WAKE + varlık testi yapar).
5. `mode = 10` (CHECK_CLEAR), **aynı pattern_sel ve aynı seed**, `start` pulse.
6. `done` bekle: **test_result = 1, c_fail = 0, c_pass = 2 × len** (32 KB'da 65 536); bölge 0x00'a temizlendi.
   c_fail > 0 ise first_fail_addr / exp / act ilk uyuşmazlığı gösterir. Temizleme yine yapılır.
7. İsteğe bağlı: `mode = 00` (FULL), `pattern_sel = 000` ile tam bellek testi (~162 ms).

**Not:** 2. adımdan sonra 5. adım koşulana kadar bellekte test verisi kalır (kasıtlı).

## Hata kodları
**Driver (err_code)**
| Kod | Ad | Sınıf | Sonuç |
|---|---|---|---|
| 1 | CFG_RANGE | konfigürasyon | SPI yok, ready değişmez |
| 2 | NO_DEVICE | varlık testi | ready = 0, sonraki start INIT |
| 5 | WR_UNDERRUN | yapısal | WR_STALL_CLKS boyunca wr_valid yok; core_rst, ready = 0 |
| 8 | PROGRESS_TIMEOUT | yapısal | PROG_TO_CLKS boyunca core handshake'i yok; core_rst, ready = 0 |
| 9 | SYNC_ID | yapısal | yanlış / beklenmeyen SYNC |
| A | UNEXPECTED_SDI | yapısal | beklenmeyen sdi kelimesi |
| B | MISSING_SDI | yapısal | SYNC'te sdi eksik |

**Test IP (test_err)**: 1 STATUS_NOT_DEFAULT, 2 STATUS_FIX_FAIL, 3 DRV_ERR (drv_err_code = driver kodu),
4 STOPPED, 5 CFG_INVALID (mode 11, pattern ≥ 101, len 0, bölge > 32768; SPI yok). Okuma uyuşmazlığı hata
kodu değildir: c_fail artar, test sürer, test_result = 0.

**Bellek içeriği hakkında:**
- **stop**: o anki driver işlemi biter, test durur. Bellekte test verisi kalabilir.
- **WR_UNDERRUN**: CS kelime sınırında kalkar; o ana kadar yazılan byte'lar bellekte kalır.
- **Driver hatası / reset**: test verisi kalabilir. Yapısal hata bir byte'ın ortasında core_rst'e denk
  gelirse CS byte ortasında kalkar: tamamlanan byte'lar yazılıdır, yarım byte yazılmaz (modelde; datasheet
  "partial or aborted access" der, DS-5). WRDI gönderilmemiştir; sonraki INIT WEL'i kapatır.
- **Abort yolunda tCSH garanti değildir; yalnız core arızasında olur** (core_rst SCK high iken gelirse CS ↑ ile
  SCK ↓ aynı anda, T15(c)). Normal akışta tCSH ≥ 70 ns.
- **WRITE_ONLY** bilerek veri bırakır (CHECK_CLEAR temizler).

## Doğrulama özeti
Ayrıntı: `sim/SONUCLAR.txt`. GHDL 4.1 (`--std=08`, `--synth`) → Icarus 12. Core SHA-256 her fazın başında
ve sonunda aynı; `common/`, `AD7923/`, `HI8436/` değişmedi.
- **Model** (`tb/mr25h256_model.v`): protokol, koruma, uyku, kötümser WEL; fSCK, tWH/tWL, tCS, tCSS/tCSH,
  tSU/tH, mod, tPU, tRDP, HOLD kontrolleri; kancalar (çip yok, uyku, status, stuck-at, aliasing, byte bozma,
  power-cycle, RDSR bozma, WRSR yok sayma).
- **Driver** T01–T25: tV 5 ve 25 ns 25/25, SDI_DELAY = 1 alt kümesi 10/10. NEG tV 45 ns BAŞARISIZ (beklenen).
  Zamanlama ihlali 0 (tek istisna T15(c)'deki beklenen abort tCSH ihlali).
- **Test IP** T30–T46 + T31b: tV 5 ve 25 ns 18/18, NEG BAŞARISIZ (beklenen), ihlal 0. T30 32 KB FULL ALL
  c_pass 163 840 / 161,536 ms. T35: stuck-at-0/1 × bit 0..7 (16 alt koşu) karşılaştırıcının her bitini kanıtlar.
  Beklenen c_pass / c_fail / first_fail / son bellek TB referansından.
- **Flop kontrolü**: mr25h256_top 83 grup / 406 bit, mr25h256_test_top 112 / 675; reset'siz flop 0,
  türetilmiş async reset 0.
- **Mutation**: driver 13 + N1 (sync reset), test IP 11 + TN1, hepsi yakalandı.

## Açık işler / sorular
- Questa koşusu (`.do` dosyaları hazır), Libero sentezi, gerçek kartta test.
- Kart soruları (ANALIZ.md H): K-1 rst_n ile MRAM VDD sırası (tPU dayanağı), K-2 MISO pull, K-3 iz / I/O
  gecikmeleri (MISO bütçesi), K-4 VDD ve I/O standardı, K-5 WP/HOLD pull-up'ları, K-6 parça numarası,
  K-8 kenar süreleri, K-9 MRAM gücü ayrı kesilebilir mi, K-10 sonuçların okunma yolu.
- Datasheet soruları: DS-1 uyanık çipe WAKE (kartta denenecek; gerekirse DO_WAKE = false), DS-2 WRITE/WRSR
  sonrası WEL, DS-3 tDIS, DS-4 tCSH referans kenarı, DS-5 yarım byte, DS-6 tablo numaraları, DS-7 status bit 0.
