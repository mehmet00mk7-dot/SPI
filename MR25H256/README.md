# MR25H256: Everspin MR25H256A (32K × 8 SPI MRAM) driver + test pattern IP

## Amaç
CPU'suz FADEC sistemi (Microchip PolarFire) SPI tarafında MR25H256A seri MRAM'i için iki IP:
1. **`mr25h256_drv`**: generic bellek erişim driver'ı (READ / WRITE / RDSR / WRSR). Belleğin nasıl
   kullanıldığını bilmez. INIT (tPU, WAKE, varlık testi) ve WRITE/WRSR etrafındaki WREN/WRDI'yi
   kendisi yapar. Ortak SPI master core `common/rtl/async/spi_exec` ile çalışır.
2. **`mr25h256_test_pattern`**: kart testi için driver'ın önüne takılan test IP'si; `mr25h256_test_top`
   ikisini birleştiren kart test top'u.

MRAM'de kalıcı veri saklanmaz; kart testi yapılır ve test sonunda bölge CLEAR_VALUE ile temizlenir
(ANALIZ.md C). Datasheet: `docs/datasheet/MR25H256_MR25H256A_Datasheet.pdf` (Rev. 1.5, 3/2018).
Analiz ve onaylı kararlar: `docs/ANALIZ.md`.

## Durum
| Faz | İçerik | Durum |
|---|---|---|
| 1 | Datasheet analizi, onaylı kararlar (`docs/ANALIZ.md`) | onaylandı |
| 2 | Driver RTL + top + model + TB (T01–T26) + flop kontrolü + mutation | onaylandı |
| 3 | Test pattern IP + test_top + TB (T30–T46) + test_top flop kontrolü | bu faz |
| 4 | Teslim: blok/FSM diyagramları (.drawio), konuşma notları | açık |

## Dosyalar
| Dosya | İçerik |
|---|---|
| `rtl/mr25h256_drv.vhd` | Driver: control FSM (INIT, işlem paket dizileri, hata), packer, SDO besleyici, SDI alıcı, tPU / tRDP / ilerleme / stall sayaçları |
| `rtl/mr25h256_top.vhd` | Driver + `spi_exec` + `p_core_resetn`; gnt = '1', sdi_data_ready = sync_ready = '1', WP/HOLD = '1' |
| `rtl/mr25h256_test_pattern.vhd` | Test IP: P0 status kontrolü, geçiş listesi, generator (0x55/0xAA/ADDR/LFSR/CLR), karşılaştırıcı, bypass mux |
| `rtl/mr25h256_test_top.vhd` | Test IP + `mr25h256_top` (kart test top'u) |
| `tb/mr25h256_model.v` | MR25H256 modeli: protokol, status / koruma (Tbl 3–5), uyku, kötümser WEL, AC timing kontrolleri, test kancaları |
| `tb/tb_mr25h256_drv.v` | Driver testleri T01–T25 (+ T26 SDI_DELAY alt kümesi) |
| `tb/tb_mr25h256_test.v` | Test IP testleri T30–T46 (TB kendi referansıyla c_pass/c_fail/first_fail hesaplar) |
| `sim/run_mr25h256_test_vhdl.sh` | GHDL synth → Icarus. `[T_V] [SDI_DELAY] [RTL_DIR]` |
| `sim/run_mr25h256_drv_vhdl.sh` | GHDL synth → Icarus. `[T_V] [SDI_DELAY] [SUBSET] [RTL_DIR]`, `NEG=1` ortam değişkeni |
| `sim/run_flop_check.sh`, `sim/check_flops.py` | Netlist flop yapısı + WP/HOLD sabit '1' kontrolü. `[RTL] [DW] [TOP]`, TOP = mr25h256_test_top da |
| `sim/run_drv_mutation.sh` | 13 mutation + sync reset negatif kontrolü (N1) |
| `sim/run_questa_mr25h256_drv_vhdl.do` | Questa akışı (VHDL kaynak doğrudan; bu ortamda koşulmadı) |
| `sim/SONUCLAR.txt`, `sim/log/` | Sonuçlar, SHA-256 kontrol çıktısı |
| `docs/ANALIZ.md`, `docs/analiz/` | Faz 1 analizi, paket zamanlama ölçümü |

## Arayüz (`mr25h256_top`)
**Sistem tarafı** (clk ile senkron; ANALIZ.md Ö-1)
| Sinyal | Yön | Genişlik | Anlam |
|---|---|---|---|
| clk, rst_n | in | 1 | 100 MHz; async aktif-düşük reset (reset synchronizer'dan) |
| start | in | 1 | busy = 0 iken: op/addr/len/sr_wdata latch'lenir, işlem başlar. busy iken yok sayılır |
| op | in | 2 | 00 READ, 01 WRITE, 10 RDSR, 11 WRSR |
| addr | in | 15 | READ/WRITE başlangıç adresi |
| len | in | 16 | 1..32768 byte; RDSR/WRSR'de yok sayılır |
| wr_data / wr_valid / wr_ready | in/in/out | 8/1/1 | WRITE verisi, driver çeker; byte wr_valid = wr_ready = 1 clock'unda alınır |
| rd_data / rd_valid / rd_last | out | 8/1/1 | READ verisi; byte başına 1 clk rd_valid, son byte'ta rd_last (ready yok) |
| sr_wdata / sr_rdata | in/out | 8/8 | WRSR verisi / son RDSR değeri (INIT dahil) |
| ready | out | 1 | INIT başarılı |
| busy / done | out | 1/1 | IDLE dışı / kabul edilen her start'ın sonunda 1 clk (hatalı dahil) |
| err / err_code | out | 1/4 | sticky, yeni start ile temizlenir (tablo aşağıda) |

**MR25H256A pinleri** (s.5 Tbl 1): `spi_cs_n`, `spi_sclk`, `spi_mosi` (SI), `spi_miso` (SO),
`spi_wp_n` = '1', `spi_hold_n` = '1' (reset anından itibaren sabit; kartta pull-up).

**Generic'ler**
| Generic | Varsayılan | Not |
|---|---|---|
| CLKS_PER_US | 100 | 100 MHz |
| CLK_DIV | 2 | SCLK 16,67 MHz (≤ 40 MHz, s.17) |
| CS_T | 1 | tCSS 120 ns, tCSH 100/70 ns (CS_T = 0'da tCSH(SCK↓) marjı 0) |
| DATA_WIDTH | 8 | core kelime genişliği; word_length her zaman 8 |
| SDI_DELAY | 0 | MISO örnekleme SCK↓ + 40 ns (+10 ns/adım); tV + kart için 30 ns bütçe |
| TPU_US | 400 | s.16 tPU; rst_n kalkışından sayılır (K-1) |
| DO_WAKE | true | INIT'te WAKE + tRDP (s.12) |
| TRDP_US | 400 | s.18 tRDP |
| PROG_TO_CLKS | 1000 | 10 µs ilerleme timeout'u |
| WR_STALL_CLKS | 100000 | 1 ms wr_valid bekleme sınırı |
| CORE_RST_CLKS | 4 | yapısal hata sonrası core_rst |

## Nasıl çalışır
- **Paket = bir CS çevrimi = bir SPI komutu**: `CONFIG clk_div → CONFIG mode (Mode 0) → CONFIG
  word_length (8) → CS aktif → TRANSFER başlık (opcode [+ AH AL | + status]) → [TRANSFER veri,
  ≤ 256 kelimelik parçalar] → CS pasif → SYNC id`. A15 = 0 gönderilir (s.10–11).
- **İşlemler**: READ = [READ]; RDSR = [RDSR]; WRITE = [WREN][WRITE][WRDI]; WRSR = [WREN][WRSR][WRDI].
  WRDI her zaman gönderilir: datasheet WEL'in WRITE/WRSR sonrası sıfırlandığını söylemiyor (DS-2).
- **INIT** (reset, yapısal hata ve NO_DEVICE sonrasındaki ilk start'ta): tPU (rst_n'den) ve önceki
  WAKE'ten tRDP dolana kadar bekle → WAKE → tRDP → WREN → RDSR1 → WRDI → RDSR2. RDSR1.WEL = 1,
  RDSR2.WEL = 0 ve RDSR1 xor RDSR2 = 0x02 değilse NO_DEVICE. Sonra istenen işlem aynı busy aralığında.
- **Aralık kontrolü** INIT'ten önce: READ/WRITE'ta len = 0 veya addr + len > 32768 → CFG_RANGE, SPI yok.
- **Yazma verisi gecikirse** SCLK byte sınırında durur (s.5 "clock can be stopped at any time").

**Süreler** (start → done, simülasyonda ölçüldü, varsayılan generic'ler): RDSR 1,35 µs; READ 256
124,72 µs; WRITE 4096 1 969,89 µs; READ 4096 1 968,21 µs; WRITE 32768 15 734,69 µs; READ 32768
15 733,01 µs; INIT + RDSR (reset sonrası ilk, gerçek tPU/tRDP) 806,55 µs.

## Hata kodları (err_code)
| Kod | Ad | Sınıf | Sonuç |
|---|---|---|---|
| 1 | CFG_RANGE | konfigürasyon | SPI yok, ready değişmez |
| 2 | NO_DEVICE | varlık testi | ready = 0, sonraki start INIT |
| 5 | WR_UNDERRUN | yapısal | core_rst, ready = 0 |
| 8 | PROGRESS_TIMEOUT | yapısal | core_rst, ready = 0 |
| 9 | SYNC_ID | yapısal | core_rst, ready = 0 |
| A | UNEXPECTED_SDI | yapısal | core_rst, ready = 0 |
| B | MISSING_SDI | yapısal | core_rst, ready = 0 |

**Dikkat (bellek içeriği):**
- WR_UNDERRUN'da CS kelime sınırında kalkar; o ana kadar yazılan byte'lar bellekte kalır.
- Yapısal hata bir byte'ın ortasında core_rst'e denk gelirse (UNEXPECTED_SDI, PROGRESS_TIMEOUT,
  reset) CS byte ortasında kalkar: tamamlanan byte'lar yazılıdır, yarım byte yazılmaz (modelde;
  datasheet "partial or aborted access" der, DS-5). Bu durumda WRDI gönderilmemiştir; WEL açık
  kalabilir, sonraki start'ın INIT'i WRDI ile kapatır.
- **Abort yolunda tCSH garanti değildir; yalnız core arızasında olur.** core_rst SCK high iken
  gelirse CS ↑ ile SCK ↓ aynı anda olur (tCSH = 0). Normal akışta tCSH ≥ 70 ns (T15(c)).

## Doğrulama özeti
Ayrıntı: `sim/SONUCLAR.txt`. GHDL 4.1 (`--std=08`, `--synth`) → Icarus 12.
- Driver T01–T25: tV = 5 ns ve 25 ns 25/25, SDI_DELAY = 1 alt kümesi 10/10; NEG tV = 45 ns
  BAŞARISIZ (beklenen). Model zamanlama ihlali 0; tek istisna T15(c)'deki beklenen abort tCSH ihlali.
- Test IP T30–T46: 5 ns ve 25 ns 18/18, NEG BAŞARISIZ (beklenen), ihlal 0.
  **32 KB FULL / ALL: 161,536 ms** (INIT dahil). c_pass / c_fail / first_fail TB referansıyla birebir.
- Flop kontrolü (mr25h256_top 83 grup / 406 bit, mr25h256_test_top 112 / 675), mutation (driver 13 + N1,
  test IP 10 + TN1), core SHA-256 başta/sonda aynı.

## Test pattern IP (özet)
`mode`: 00 FULL, 01 WRITE_ONLY, 10 CHECK_CLEAR. `pattern_sel`: 000 ALL, 001 0x55, 010 0xAA, 011 ADDR,
100 LFSR (byte başına 8 adım, seed 0 → 0xACE1). P0: status 0x00 değilse STATUS_FIX'e göre test_err 1 veya
WRSR 0x00. Çıkışlar: c_pass, c_fail, test_result, busy, done, phase, pat_cur, test_err (1 STATUS_NOT_DEFAULT,
2 STATUS_FIX_FAIL, 3 DRV_ERR, 4 STOPPED, 5 CFG_INVALID), drv_err_code, first_fail_addr/exp/act.
Bypass (HAS_BYPASS): test IDLE iken `bypass = 1` → driver ext_* portlarına bağlanır.
**Bellek içeriği:** WRITE_ONLY test verisini bilerek bırakır (CHECK_CLEAR temizler); stop, sürücü hatası
veya reset durumunda da bellekte test verisi kalabilir.

## Açık işler
- Diyagramlar (.drawio: blok, FSM, paket zamanlaması) ve konuşma notları (faz 4). Questa akışı bu ortamda koşulmadı.
- Kart soruları ANALIZ.md H: K-1…K-6, K-8…K-10. Datasheet soruları DS-1…DS-7 (DS-1 WAKE'in uyanık
  çipe etkisi kartta denenecek).
