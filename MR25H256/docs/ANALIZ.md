# MR25H256A driver + test pattern IP: datasheet analizi (Faz 1)

Kaynak: **Everspin MR25H256 / MR25H256A datasheet, Rev. 1.5 (3/2018)**,
`docs/datasheet/MR25H256_MR25H256A_Datasheet.pdf`, 24 sayfa (baştan sona okundu).
Referanslar "s.N" (sayfa), "Tbl N" (tablo), "Şekil N" (figure) biçimindedir.
Paket zamanlamaları `common/rtl/async/spi_exec` netlist'i ile **simülasyonda ölçülmüştür**
(core'a dokunulmadı): `docs/analiz/run_olcum.sh` → `docs/analiz/olcum_sonuc.txt`.
İşlem ve test süreleri bu ölçümlerden `docs/analiz/sure_hesap.py` ile hesaplandı → `docs/analiz/sure_sonuc.txt`.

Faz 1 onaylandı (Ö-1…Ö-18 onaylı; Ö-6 NO_DEVICE'a eklendi; Ö-10 byte başına 8 adım olarak değişti;
K-7: korunacak veri yok, bütün bölge kullanılır). Diğer kart soruları açık listede kalır.

Parça: **MR25H256AMDF** (AEC-Q100 Grade 1, −40…+125 °C, 8-DFN Small Flag, tray; s.20 Tbl 14–15).

---

## A) Entegre özeti

### A.1 Organizasyon
- 256 Kbit seri MRAM, **32K × 8** (s.4 Overview). Dizi 32 KB, adres sayacı 15 bit (s.4 Şekil 1).
- Yazma gecikmesi yok, dayanıklılık sınırsız, saklama > 20 yıl, güç kaybında otomatik koruma (s.1 Features;
  s.11 "No write delays … without write delays or data polling").
- **Sayfa / sektör / erase yok**: "MRAM is a random access memory rather than a page, sector, or block
  organized memory" (s.11). Datasheet'te erase veya "fabrika ayarına dön" komutu yok (s.6 Tbl 2).
- Dizinin fabrika içeriği datasheet'te **tanımlı değil**. Tanımlı tek fabrika değeri status register:
  "All bits in the status register are pre-set from the factory to the '0' state" (s.6).
- MR25H256 ile MR25H256A aynı spesifikasyona sahip (s.1 "Both versions have the same specifications").
- Kenar bilgi: Hmax = 12 000 A/m (yazma ve okuma/bekleme, s.13 Tbl 6). Driver'ı ilgilendirmez.

### A.2 Pinler (s.5 Şekil 3, Tbl 1)
| Pin | No | Yön | Görev (datasheet) | Bizde |
|---|---|---|---|---|
| CS | 1 | giriş | Aktif-düşük. CS high iken girişler yok sayılır, SO Hi-Z, çip standby | `spi_cs_n` (core `cs(0)`); kartta pull-up var |
| SO | 2 | çıkış | Yalnız okumada sürülür, diğer zamanlarda Hi-Z. HOLD low iken Hi-Z. **SCK düşen kenarında değişir** | `spi_miso` |
| WP | 3 | giriş | Low iken status register'a yazma engellenir (diziye etkisi yok) | `spi_wp_n` = sabit '1' (+ kartta pull-up) |
| VSS | 4 | besleme | Toprak | – |
| SI | 5 | giriş | **SCK yükselen kenarında örneklenir**, diğer zamanlarda yok sayılır | `spi_mosi` |
| SCK | 6 | giriş | ≤ 40 MHz; Mode 0 ve Mode 3; "operation is static so the clock can be stopped at any time" | `spi_sclk` |
| HOLD | 7 | giriş | Low iken işlem askıya alınır, CS/SCK geçişleri yok sayılır. **HOLD geçişleri yalnız CS low iken olmalı** | `spi_hold_n` = sabit '1' (+ kartta pull-up) |
| VDD | 8 | besleme | 2,7…3,6 V (genel); **Grade 1: 3,0…3,6 V** (s.14 Tbl 7) | kart (AÇIK SORU K-4) |

Paylaşılan hat notu: SCK/SO/SI ortak, her cihaza ayrı CS ve HOLD (s.4 Şekil 2). Bizim kartta hat yalnız MRAM'e ait.

### A.3 SPI protokolü (s.6)
- Mode 0 (CPOL=0, CPHA=0) veya Mode 3. **Mod, CS düşerken SCK seviyesinden belirlenir** (s.6 1. paragraf).
  Bizde Mode 0: CS düşerken SCK = 0 olmalı (ölçüldü: ihlal 0, `olcum_sonuc.txt`).
- Giriş SCK ↑'de alınır, çıkış SCK ↓'de değişir (her iki modda) (s.6, s.5 Tbl 1).
- **Her CS aktif aralığında tek komut**; yeni komut için CS pasif olmalı (s.6).
- **CS byte sınırında kalkmalı** ("a multiple of 8 clock cycles from CS dropping"), yoksa kısmi/iptal
  erişim (s.6). Ölçüm: önerilen bütün paketlerde byte sınırı dışı CS ↑ = 0.
- Byte'lar MSB önce (s.7–12 Şekil 4–11).

### A.4 Komut seti (s.6 Tbl 2)
| Komut | Kod | Adres byte | Veri byte | Driver kullanımı |
|---|---|---|---|---|
| WREN | 06h | 0 | 0 | WRITE / WRSR öncesi, INIT varlık testi |
| WRDI | 04h | 0 | 0 | WRITE / WRSR sonrası, INIT varlık testi |
| RDSR | 05h | 0 | 1 | RDSR işlemi, INIT varlık testi |
| WRSR | 01h | 0 | 1 | WRSR işlemi |
| READ | 03h | 2 | 1…∞ | READ işlemi |
| WRITE | 02h | 2 | 1…∞ | WRITE işlemi |
| SLEEP | B9h | 0 | 0 | **Kullanılmaz** (onaylı karar) |
| WAKE | ABh | 0 | 0 | INIT (DO_WAKE = true) |

### A.5 Status register ve koruma (s.6–7 Tbl 3–5)
**Tbl 3 bit atamaları:** bit7 SRWD, bit6–4 don't care, bit3 BP1, bit2 BP0, bit1 WEL, bit0 don't care.
- Bit 6,5,4,0 kullanıcı tarafından değiştirilebilir, bellek işleyişini etkilemez (s.6).
- Bit 0 (WIP) bellek tarafından yazılmaz (yazma gecikmesi yok) (s.7 RDSR).
- Fabrika değeri: bütün bitler 0 → **0x00** (s.6).
- WEL hariç bitler kalıcı (non-volatile); WEL power cycle'da 0'a döner (s.9 WRSR).

**Tbl 4 blok koruma (BP1 BP0):** 00 yok · 01 üst çeyrek (0x6000–0x7FFF) · 10 üst yarı (0x4000–0x7FFF) · 11 hepsi.
(Adres aralıkları 32 KB'lık diziden türetildi; datasheet yalnız "Upper Quarter / Upper Half" der.)

**Tbl 5 koruma modları:**
| WEL | SRWD | WP | Korumalı bloklar | Korumasız bloklar | Status register |
|---|---|---|---|---|---|
| 0 | X | X | korumalı | **korumalı** | korumalı |
| 1 | 0 | X | korumalı | yazılabilir | yazılabilir |
| 1 | 1 | Low | korumalı | yazılabilir | korumalı |
| 1 | 1 | High | korumalı | yazılabilir | yazılabilir |

- "When WEL is reset to 0, writes to all blocks and the status register are protected" (s.7).
- SRWD = 1 iken SRWD/BP0/BP1'i değiştirmek için WP high olmalı (s.7). Bizde WP sabit high → status her
  zaman (WEL=1 iken) yazılabilir.
- Korumalı bölgeye / WEL=0 iken yazma **sessizce yok sayılır**: datasheet hata bildirimi tanımlamıyor.
  Test IP'nin P0 status kontrolünün gerekçesi budur.

### A.6 Çerçeveler (s.7–12)
| Komut | CS low içindeki bitler | SO | Şekil |
|---|---|---|---|
| RDSR | 05h + 8 bit status (bit 7 önce) | 8.–15. clock'ta status, öncesi Hi-Z | s.7 Şekil 4 |
| WREN | 06h (8 clock) | Hi-Z | s.8 Şekil 5 |
| WRDI | 04h (8 clock). "WEL bit is reset to 0 on power-up or completion of WRDI" | Hi-Z | s.8 Şekil 6 |
| WRSR | 01h + status byte (16 clock). WEL=1 ve Tbl 5 uygunsa yazılır | Hi-Z | s.9 Şekil 7 |
| READ | 03h + 16 bit adres (A15 = X, A14..A0) + veri; CS kalkana kadar sıralı okuma | 32. clock'tan itibaren (adres son bitinden sonraki ↓) | s.10 Şekil 8 |
| WRITE | 02h + 16 bit adres + veri byte'ları; CS kalkana kadar sıralı yazma | Hi-Z | s.11 Şekil 9 |
| SLEEP | B9h; tDP sonra uyku. Uykuda **tek geçerli komut WAKE** | Hi-Z | s.12 Şekil 10 |
| WAKE | ABh; tRDP sonra standby. **CS, tRDP bitene kadar high kalmalı** | Hi-Z | s.12 Şekil 11 |

- READ/WRITE: "Only address bits 0-14 are decoded"; "The address counter will roll over to 0000h when the
  address reaches the top of memory"; "The entire memory can be read/written in a single command" (s.10, s.11).
- READ/WRITE'ın en fazla byte sayısı yok ("1 to ∞", s.6 Tbl 2). Adres sarması datasheet davranışıdır;
  driver bunu CFG_RANGE ile engeller (onaylı karar).
- Arka arkaya WRITE komutları arasında bekleme gerekmez (s.11).
- SLEEP'te güç kesilirse, güç gelince çip normal standby'a girer (s.12). Yani WAKE yalnız "FPGA reset /
  yeniden yükleme oldu ama MRAM'in gücü kesilmedi ve önceki tasarım çipi uyuttu" durumunda gerekir.

### A.7 Power-up (s.16 Tbl 12, Şekil 14)
- **tPU ≥ 400 µs**: VDD(min)'e ulaşıldıktan sonra ilk CS low'a kadar beklenmeli. Bu sürede "Chip Selection
  not allowed" (Şekil 14).
- CS, power-up sırasında VDD'yi izlesin diye VDD'ye pull-up yapılmalı (s.16). Kartta var (onaylı karar).
- VWI (write inhibit) 2,2…2,7 V (Tbl 12): bu gerilimin altında yazma engellenir.
- Grade 1 VDD(min) = 3,0 V (s.14 Tbl 7). FPGA VDD(min) anını göremez: driver tPU'yu `rst_n` kalkışından
  sayar (AÇIK SORU K-1).

### A.8 Elektriksel (s.14 Tbl 7–9, s.15 Tbl 10–11)
- VIH ≥ 2,2 V, VIL ≤ 0,8 V; VOH ≥ 2,4 V @ −4 mA (Tbl 7–8). → FPGA bankası LVCMOS33 uygun (K-4).
- IDD okuma ≤ 10 mA @ 40 MHz, yazma ≤ 27 mA @ 40 MHz, standby ≤ 115 µA, uyku ≤ 30 µA (Tbl 9).
- Giriş kapasitesi ≤ 6 pF, I/O ≤ 8 pF (Tbl 10). AC ölçüm koşulu: 1,5 V referans, 2 ns rise/fall, CL = 30 pF
  (Tbl 11, Şekil 13).

### A.9 AC timing (s.17–18 Tbl 13, s.19 Şekil 15–16)
| Sembol | Parametre | Min | Max |
|---|---|---|---|
| fSCK | SCK frekansı | 0 | 40 MHz |
| tRI / tRF | giriş rise / fall | – | 50 ns |
| tWH / tWL | SCK high / low | 11 ns | – |
| tCS | CS high süresi | 40 ns | – |
| tCSS | CS setup (CS ↓ → ilk SCK ↑) | 10 ns | – |
| tCSH | CS hold (son SCK → CS ↑) | 10 ns | – |
| tSU / tH | SI setup / hold (SCK ↑'ye göre) | 5 ns | – |
| tV | SCK ↓ → SO geçerli; **Grade 1, VDD 3,0–3,6 V: 0…10 ns** | 0 | 10 ns |
| tHO | SO hold (SCK ↓ sonrası) | 0 | – |
| tHD / tCD | HOLD setup / hold | 10 ns | – |
| tLZ / tHZ | HOLD → SO low-Z / high-Z | – | 20 ns |
| tWPS / tWPH | WP setup (CS ↓ öncesi) / hold (CS ↑ sonrası) | 5 ns | – |
| tDP | uykuya giriş | 3 µs | – |
| tRDP | uykudan çıkış | 400 µs | – |
| tDIS | output disable (CS ↑ → SO Hi-Z) | 12 ns (yalnız "Min" sütununda) | – |

Not: tDIS'in yalnız Min değeri verilmiş; anlamca Max olmalı (AÇIK SORU DS-3). Hat yalnız MRAM'e ait ve
sonraki CS ↓ ≥ 190 ns sonra geldiği için bizi etkilemez.
Şekil 15'te tCSH oku son SCK **düşen** kenarından başlıyor gibi; iki yorum için de ölçüm verildi (B).

---

## B) Timing tablosu

Koşul: 100 MHz, **CLK_DIV = 2 → fSCK = 16,67 MHz** (60 ns), Mode 0, **CS_T = 1**, SDI_DELAY = 0.
"Bizim" sütunu FPGA pininde, simülasyonda ölçülen değerdir (`olcum_sonuc.txt`, parantez içi CS_T = 0).
Kart üzerindeki skew ve FPGA I/O gecikmeleri dahil değildir (AÇIK SORU K-3).

| Parametre | Datasheet (s.17–18 Tbl 13) | Bizim | Marj |
|---|---|---|---|
| fSCK | ≤ 40 MHz | 16,67 MHz | 23,3 MHz (%58) |
| tWH | ≥ 11 ns | 30 ns | +19 ns |
| tWL | ≥ 11 ns | 30 ns (paket içinde TRANSFER arası en uzun low 80 ns; min sınır yok) | +19 ns |
| tCSS | ≥ 10 ns | 120 ns (60) | +110 ns |
| tCSH (son SCK ↑ → CS ↑) | ≥ 10 ns | 100 ns (40) | +90 ns |
| tCSH (son SCK ↓ → CS ↑, Şekil 15 yorumu) | ≥ 10 ns | 70 ns (10) | +60 ns (CS_T=0'da yalnız 0 ns marj → CS_T = 1 şart) |
| tCS (paketler arası CS high) | ≥ 40 ns | ≥ 190 ns (ölçümde 200 ns, 1 clk TB boşluğuyla; CS_T=0: 80) | +150 ns |
| tSU (SI) | ≥ 5 ns | 30 ns | +25 ns (SCK–SI kart skew'i hariç) |
| tH (SI) | ≥ 5 ns | 30 ns | +25 ns |
| CS ↓ anında SCK (mod algılama, s.6) | Mode 0 için 0 | 0 (ihlal 0) | – |
| CS ↑ byte sınırında (s.6) | 8'in katı clock | her pakette 8'in katı | – |
| tRI / tRF | ≤ 50 ns | FPGA I/O + kart | driver kontrol etmez (K-8) |
| tV | ≤ 10 ns (Grade 1) | aşağıda MISO bütçesi | |
| tHO | ≥ 0 | aşağıda | |
| tPU | ≥ 400 µs | TPU_US = 400, `rst_n` kalkışından | 0 µs + (rst_n'nin VDD(min)'den ne kadar sonra kalktığı, K-1) |
| tRDP | ≥ 400 µs | TRDP_US = 400, WAKE paketinin SYNC'inden (CS ↑'den ≥ 70 ns sonra) | ≥ +0,07 µs (ÖNERİ Ö-4) |
| tWPS / tWPH | ≥ 5 ns | WP sabit high | n/a |
| tHD / tCD / tLZ / tHZ | HOLD | HOLD sabit high | n/a |
| tDP | ≥ 3 µs | SLEEP kullanılmaz | n/a |

### B.1 MISO okuma marjı
Core MISO'yu, SCLK pin register'ının 1 clk'ı + SDI_DELAY kadar gecikmeli örnekler
(`spi_exec_shiftreg.vhd` RX delay line). Ölçülen örnekleme anı (FPGA pinine göre, I/O gecikmesi 0):

**t_örnek = SCK ↓ + 40 ns + 10 ns × SDI_DELAY**

SO_DLY taraması (SCK ↓ pininden SO değişimine kadar toplam gecikme; READ 64 byte + RDSR, `olcum_sonuc.txt`):

| SDI_DELAY | Doğru okunan SO_DLY | İlk hatalı | Örnekleme anı |
|---|---|---|---|
| 0 | 0…39 ns | 40 ns | SCK ↓ + 40 ns (= SCK ↑ + 10 ns) |
| 1 | 0…49 ns | 50 ns | SCK ↓ + 50 ns |
| 2 | 0…59 ns | 60 ns | SCK ↓ + 60 ns (= sonraki SCK ↓) |

Gerçek kartta toplam gecikme:
`SO_DLY = t_CO(SCK pini) + t_PCB(SCK) + tV + t_PCB(SO) + t_IN(MISO → flop) + t_SU(flop)`

- **Setup koşulu:** SO_DLY < 40 + 10·SDI_DELAY ns. tV = 10 ns (Grade 1 max) çıkarılınca FPGA I/O + kart
  gidiş-dönüş için kalan bütçe: **SDI_DELAY=0: 30 ns**, 1: 40 ns, 2: 50 ns.
- **Hold koşulu:** SO bir sonraki değişimini en erken sonraki SCK ↓ (+60 ns) + tHO (0) + gecikmeler
  sonra yapar. Hold marjı = 60 − (40 + 10·SDI_DELAY) + d_min − t_H(flop) =
  **SDI_DELAY=0: 20 ns + d_min**, 1: 10 ns + d_min, 2: 0 ns + d_min (riskli).
- Örnek (varsayım, K-3'te kesinleşecek): t_CO + 2·t_PCB + t_IN + t_SU ≈ 10 ns → SDI_DELAY=0'da setup
  marjı ≈ 20 ns, hold marjı ≈ 20 ns. Dengeli olan **SDI_DELAY = 0** (onaylı varsayılan).
- Test köşeleri (onaylı): model tV + kart = 5 ns ve 25 ns (ikisi de geçer), **negatif köşe 45 ns**
  (SDI_DELAY=0'da kesin hatalı okuma; testin fail'i yakaladığı gösterilecek).

Bilgi: CLK_DIV = 1 (25 MHz) datasheet'e uyar (tWH/tWL 20 ns ≥ 11) ama MISO bütçesi 30 ns'ye
(tV hariç 20 ns) iner. Onaylı değer CLK_DIV = 2; değişiklik önerilmiyor.

---

## C) ONAYLI KARARLAR (kullanıcı tarafından onaylandı, aynen)

=== ONAYLI KARARLAR (kullanıcı) ===

GENEL
- Amaç: MRAM'de kalıcı bir şey saklanmayacak; kart testi yapılacak. Test bitince bellekte test
  verisi kalmayacak (temizleme aşaması).
- Datasheet'te erase / "fabrika ayarı" komutu yok; dizinin fabrika içeriği tanımsız. Sadece status
  register'ın fabrika değeri tanımlı: 0x00 (s.6). "Default'a döndürmek" = bölgeye CLEAR_VALUE
  (varsayılan 0x00) yazıp geri okuyarak doğrulamak.
- Kart: SPI hattı yalnız MRAM'e ait (arbiter yok, gnt='1', CS_IDX=0). WP ve HOLD FPGA'ya pull-up ile
  bağlı. CS hattında pull-up var. Sistem clock 100 MHz. SCLK 16,67 MHz (CLK_DIV=2), Mode 0.
- Bloklar ayrı dosyalar:
    MR25H256/rtl/mr25h256_drv.vhd           generic driver
    MR25H256/rtl/mr25h256_top.vhd           driver + spi_exec + p_core_resetn (diğer *_top'larla aynı kalıp)
    MR25H256/rtl/mr25h256_test_pattern.vhd  test pattern IP (driver'ın sistem tarafı arayüzünü sürer)
    MR25H256/rtl/mr25h256_test_top.vhd      test_pattern + mr25h256_top (kart test top'u)

DRIVER (mr25h256_drv) - generic bellek erişimi, belleğin nasıl kullanıldığını bilmez
- Sistem tarafı portlar (isimler öneri; ANALIZ.md'de kesinleştir):
    start, op[1:0] (00 READ, 01 WRITE, 10 RDSR, 11 WRSR), addr[14:0], len[15:0] (1..32768),
    wr_data[7:0] / wr_valid / wr_ready   (yazma verisini driver çeker),
    rd_data[7:0] / rd_valid / rd_last    (okuma verisi; tüketici her byte'ı kabul eder, ready yok),
    sr_wdata[7:0] (WRSR verisi), sr_rdata[7:0] (son RDSR değeri),
    ready (init başarılı), busy, done (1 clk pulse), err, err_code[3:0]
  Pin tarafı (top'tan çıkar): spi_wp_n ve spi_hold_n; ikisi de reset anından itibaren sabit '1'.
- Her CS aralığında tek komut; CS byte sınırında kalkar (s.6). Kelime uzunluğu 8 bit.
- WRITE ve WRSR işlemlerinde driver kendisi: WREN → (WRITE | WRSR) → WRDI, her biri ayrı CS çevrimi.
  Gerekçe: datasheet WEL'in WRITE sonrası sıfırlandığını söylemiyor (s.8: yalnız power-up ve WRDI);
  WEL açık kalırsa hatadaki bir gürültü belleğe yazabilir.
- Adres 3 byte değil: opcode + 2 adres byte'ı; A15 = 0 gönderilir (s.10-11, yalnız A14..A0 decode).
- addr + len > 32768, len = 0 veya len > 32768 → err_code 1 (CFG_RANGE), hiçbir SPI işlemi yapılmaz
  (sessiz adres sarmasını engeller, s.10-11).
- TRANSFER komutu en fazla 256 kelime; uzun burst'ler aynı CS aralığında birden çok TRANSFER ile.
- INIT (reset sonrası ve yapısal hatadan sonraki ilk start'ta):
    1) tPU bekle (TPU_US generic, varsayılan 400; s.16), bu sürede CS hiç düşmez.
    2) DO_WAKE generic (varsayılan true): WAKE (ABh) gönder, CS high kalarak TRDP_US (400 us) bekle
       (s.12, s.18). Önceki oturum çipi uykuda bıraktıysa kurtarır. SLEEP komutu hiç kullanılmaz.
       (Uyanık çipe WAKE'in etkisi datasheet'te yok → AÇIK SORU, kartta denenecek.)
    3) Varlık testi (kalıcı hiçbir şeyi değiştirmez): WREN → RDSR (WEL=1 beklenir) → WRDI → RDSR
       (WEL=0 beklenir). Tutmazsa err_code 2 (NO_DEVICE). Son RDSR değeri sr_rdata'ya yazılır.
    4) ready = 1.
- Timeout ilerleme bazlıdır (paket uzunluğu değişken): core ile her handshake'te (cmd/sdo/sdi/sync)
  sayaç sıfırlanır; PROG_TO_CLKS (varsayılan 1000 = 10 us) boyunca ilerleme yoksa err_code 8 + core_rst.
  Sistem tarafı yazma verisini geç verirse SCLK durur; datasheet buna izin veriyor (s.5 "clock can be
  stopped at any time"). Ama WR_STALL_CLKS (varsayılan 100000 = 1 ms) boyunca wr_valid gelmezse
  err_code 5 (WR_UNDERRUN) + core_rst (CS kelime sınırında kalkar; o ana kadar yazılan byte'lar
  bellekte kalır, README'de belirt). Driver'ın kendi wr_data beklemesi PROG_TO sayacına sayılmaz.
- Hata kodları: 1 CFG_RANGE, 2 NO_DEVICE, 5 WR_UNDERRUN, 8 PROGRESS_TIMEOUT, 9 SYNC_ID,
  A UNEXPECTED_SDI, B MISSING_SDI. Yapısal hatada (5, 8, 9, A, B) ready düşer; sonraki start INIT ile başlar.
- busy iken start yok sayılır. stop yok (her start tek işlem; en uzun işlem ~16 ms).
- Generic'ler (en az): CLKS_PER_US=100, CLK_DIV=2, CS_IDX=0, CS_T=1, DATA_WIDTH=8, SDI_DELAY=0,
  TPU_US=400, DO_WAKE=true, TRDP_US=400, PROG_TO_CLKS=1000, WR_STALL_CLKS=100000, CORE_RST_CLKS=4.

TEST PATTERN IP (mr25h256_test_pattern)
- Dışarıdan start ile başlar (power-up'ta otomatik başlamaz).
- Çıkışlar (kullanıcının tanımı):
    c_pass : okunan byte beklenenle aynıysa +1
    c_fail : farklıysa +1
    test_result : tek bir fail bile varsa 0. Test hatasız bitince 1. Reset ve start'ta 0.
  Sayaçlar CNT_W generic (varsayılan 32) bit; start'ta sıfırlanır; bir koşudaki bütün karşılaştırma
  okumalarını (pattern okumaları + temizleme doğrulaması) toplar.
  Ek debug çıkışları: busy, done (pulse), phase[2:0], test_err[3:0], drv_err_code[3:0],
  first_fail_addr[14:0], first_fail_exp[7:0], first_fail_act[7:0].
  test_result = 1 ancak: done geldi, c_fail = 0, test_err = 0.
- Bölge: start_addr[14:0] ve len[15:0] portları açık. USE_CFG_PORTS generic (varsayılan false):
  false → DEF_START_ADDR (0) ve DEF_LEN (32768) generic'leri kullanılır (hi8436_top'taki DEF_* kalıbı);
  true → portlar kullanılır.
- Modlar, mode[1:0] (varsayılan akış FULL):
    00 FULL        : P0 kontrol → her pattern için [bölgeyi yaz, bölgeyi oku+karşılaştır] →
                     bölgeye CLEAR_VALUE yaz → oku+karşılaştır → done.
    01 WRITE_ONLY  : P0 kontrol → seçili pattern'i yaz → done. (Kalıcılık testi 1. adım;
                     test_result = 1 hatasız yazıldıysa; sayaçlar 0 kalır.)
    10 CHECK_CLEAR : P0 kontrol → bölgeyi oku+seçili pattern ile karşılaştır → CLEAR_VALUE yaz →
                     oku+karşılaştır → done. (Power-cycle sonrası kalıcılık testi 2. adım.)
    11             : geçersiz → test_err, hiçbir SPI işlemi yok.
  Önce bölgenin tamamı yazılır, sonra tamamı okunur (byte byte yaz-oku değil; adres hatasını gizler).
  Yazma/okuma BURST generic (varsayılan 256) byte'lık driver işlemlerine bölünür.
- Pattern'ler, pattern_sel[2:0]:
    000 ALL  (FULL modda sırayla 0x55, 0xAA, ADDR, LFSR; WRITE_ONLY/CHECK_CLEAR'da ADDR kullanılır)
    001 0x55, 010 0xAA (checkerboard: komşu bit kısa devresi)
    011 ADDR : data = addr[7:0] xor ('0' & addr[14:8])  (adrese özgü; adres hatasını/sarmayı yakalar)
    100 LFSR : 16 bit LFSR, polinom x^16+x^14+x^13+x^11+1, seed portu (0 gelirse 0xACE1), byte başına
               bir adım, düşük byte veri; okumada aynı seed'den yeniden üretilir.
    diğer    : geçersiz → test_err.
- P0 kontrol: driver ready değilse INIT'i bekler. RDSR; status 0x00 değilse (BP/SRWD birisi tarafından
  değiştirilmiş; test yazmaları sessizce yok sayılır, s.7 Tbl 4-5):
    STATUS_FIX generic = false (varsayılan) → test_err 1 (STATUS_NOT_DEFAULT), dur.
    STATUS_FIX generic = true → WRSR 0x00 + RDSR doğrula; tutmazsa test_err 2 (STATUS_FIX_FAIL).
- CLEAR_VALUE generic, varsayılan x"00".
- Driver hatası → test durur, test_err 3 (DRV_ERR), drv_err_code driver'ın kodu, test_result 0.
- stop girişi: o anki driver işlemi biter, test durur, test_err 4 (STOPPED), test_result 0.
  (Bellekte test verisi kalabilir; README'de belirt.)
- test_err 5: geçersiz mode/pattern veya bölge (len=0, start+len > 32768); hiçbir SPI işlemi yok.
- Pass-through: bypass girişi (HAS_BYPASS generic, varsayılan true). bypass='1' ve test IDLE iken
  driver'ın sistem tarafı portları doğrudan dış portlara (ext_*) bağlanır; test çalışırken bypass yok
  sayılır, test IDLE'dayken dış start yok sayılmaz. Bypass yalnız IDLE'da değişebilir (ortada değişirse
  yok say). Böylece ileride sequencer driver'ı doğrudan kullanabilir.

TESTBENCH MODELİ (MR25H256/tb/mr25h256_model.v)
- 32 KB dizi (başlangıç içeriği seed'li rastgele: fabrika içeriği tanımsız), status register (WEL hariç
  kalıcı), Tbl 4-5 koruma mantığı (WEL/SRWD/WP/BP), CS düşerken SCK seviyesinden Mode 0/3 algılama,
  uyku durumu (yalnız WAKE geçerli), CS high iken SO = 'Z', SO'da tV gecikmesi (parametre).
- WEL'i kötümser modelle: WRITE ve WRSR sonrası WEL 1'de kalır (driver'ın WRDI gönderdiği kanıtlanır).
- Kontroller (her ihlal sayılır ve raporlanır): fSCK <= 40 MHz, tWH/tWL >= 11 ns, tCS >= 40 ns,
  tCSS/tCSH >= 10 ns, tSU/tH >= 5 ns, CS byte sınırında kalkmalı, Mode 0 beklenirken CS düşerken
  SCK=1 olmamalı, power-up'tan tPU dolmadan CS düşmemeli, WAKE sonrası tRDP boyunca CS high,
  HOLD sürekli '1', WEL=0 iken WRITE/WRSR (yok sayılır + uyarı), uykudayken WAKE dışı komut.
- Test kancaları: başlangıç status değeri (BP=01, SRWD=1 vb.), uykuda başlat, "çip yok" (SO hep Z /
  sabit 0 / sabit 1), belirli hücrede stuck-at bit, iki adres aliasing'i, iki komut arasında bir byte'ı
  bozma, power-cycle (WEL sıfırlanır, dizi ve status korunur, tPU yeniden uygulanır).

DOĞRULAMA (CLAUDE.md standardına ek)
- TB beklenen c_pass/c_fail değerlerini kendi referansından hesaplar (sabit sayı yazma).
- 32 KB'lık tam FULL koşu en az bir kez; diğer testler küçük bölgelerle (süre için).
- tPU ve tRDP en az bir testte gerçek değerle; diğerlerinde DUT generic'i ve model parametresi
  birlikte küçültülebilir (ikisi her zaman eşit).
- Timing köşeleri: en az iki MISO gecikmesi (ör. 5 ns ve 25 ns) + bir negatif köşe (HI8436'daki
  NEG koşusu gibi: aşırı gecikmede testin fail'i yakaladığı gösterilir).
=== ONAYLI KARARLAR SONU ===

### C.1 ÖNERİLER (eksik detaylar; onay bekler, onaylı kararları değiştirmez)

**Driver**
- **Ö-1 Port listesi kesinleşmesi (driver sistem tarafı).** Onaylı isimler aynen kullanılır; ek
  semantik:
  | Port | Yön | Genişlik | Semantik |
  |---|---|---|---|
  | start | in | 1 | busy = 0 iken 1 clk (veya seviye) → işlem kabul edilir. op/addr/len/sr_wdata **start clock'unda latch'lenir**; işlem sırasında değişebilirler |
  | op | in | 2 | 00 READ, 01 WRITE, 10 RDSR, 11 WRSR |
  | addr | in | 15 | READ/WRITE başlangıç adresi; RDSR/WRSR'de yok sayılır |
  | len | in | 16 | 1..32768 (0x8000); RDSR/WRSR'de yok sayılır (CFG_RANGE kontrolü yapılmaz) |
  | wr_data / wr_valid / wr_ready | in/in/out | 8/1/1 | Byte, wr_valid = wr_ready = 1 olan clock'ta alınır. Driver yalnız WRITE işleminde ve tam `len` byte için wr_ready verir. Diğer zamanlarda wr_valid yok sayılır |
  | rd_data / rd_valid / rd_last | out | 8/1/1 | Her byte için 1 clk rd_valid; rd_last son byte ile birlikte. **Yalnız READ işleminde**; RDSR sonucu rd_* ile verilmez |
  | sr_wdata | in | 8 | WRSR verisi (start'ta latch) |
  | sr_rdata | out | 8 | Son RDSR değeri (INIT'in son RDSR'ı ve RDSR işlemi günceller). Reset: 0x00 |
  | ready | out | 1 | INIT başarılı. Reset'te 0; yapısal hata ve NO_DEVICE'ta 0 |
  | busy | out | 1 | IDLE dışındaki her state |
  | done | out | 1 | **Kabul edilen her start'ın sonunda 1 clk** (başarılı veya hatalı; hata kodu done ile birlikte geçerli) |
  | err / err_code | out | 1/4 | err sticky, yeni start ile temizlenir. err_code 0 = hata yok |
  Pin tarafı top'ta: spi_sclk, spi_mosi, spi_miso, spi_cs_n, spi_wp_n, spi_hold_n.
- **Ö-2 INIT tetiklenmesi.** start geldiğinde ready = 0 ise: önce aralık kontrolü (CFG_RANGE ise SPI yok,
  hemen done + err 1, ready değişmez), sonra INIT, INIT başarılıysa istenen işlem aynı busy aralığında
  yürür, tek done. INIT başarısızsa (NO_DEVICE) işlem yapılmaz.
- **Ö-3 tPU sayacı `rst_n` kalkışından** serbest çalışır (doyar); INIT yalnız kalan süreyi bekler. start
  tPU dolduktan sonra gelirse ek bekleme yok. Yapısal hatadan sonraki INIT'te tPU tekrarlanmaz (güç
  kesilmedi), WAKE + tRDP + varlık testi tekrarlanır.
- **Ö-4 tRDP ve tPU marjı.** TRDP_US = TPU_US = 400 datasheet min'ine eşit. tRDP sayacı WAKE paketinin
  SYNC'inden başladığı için gerçek bekleme ≥ 400,07 µs. Kart osilatör toleransı (ör. ±100 ppm → 0,04 µs)
  bu marjın altında. Değiştirmeye gerek görmüyorum; generic olduğu için kartta artırılabilir.
- **Ö-5 Paket = bir CS çevrimi = bir SPI komutu**, kendi SYNC id'si ile. WRITE işlemi 3 paket
  (WREN, WRITE, WRDI), WRSR işlemi 3 paket, INIT 5 paket (WAKE, WREN, RDSR, WRDI, RDSR).
  Hata olduğunda hangi komutta olduğu net; paket başı ek yük ~0,24 µs (CONFIG + CS_T + SYNC).
- **Ö-6 Varlık testini güçlendirme (Faz 2'de onaylandı, NO_DEVICE koşuluna eklendi).** Onaylı kontrol
  yalnız WEL bitine bakar. Yüzen (floating) bir MISO rastgele 0x02 / 0x00 okuyabilir. Ek kontrol: iki RDSR
  değeri WEL dışında **aynı** olmalı (RDSR1 xor RDSR2 = 0x02). Maliyeti yok.
- **Ö-7 err_code 0 = hata yok**; 3, 4, 6, 7, C–F rezerve (ileride kullanılırsa tabloya eklenir).
- **Ö-8 WR_UNDERRUN anı.** Core SDO verisi olmayınca kelime sonunda durur (`wait_for_io`), CS low kalır.
  WR_STALL sayacı yalnız bu durumda (driver'ın wr_data beklediği süre) sayar, PROG_TO sayacı durur.
  core_rst CS'yi CS_T beklemesi olmadan kaldırır; SCK o anda zaten ≥ 1 ms durmuş olduğundan tCSH sağlanır.
- **Ö-9 Kısmi byte.** PROGRESS_TIMEOUT'ta core_rst bir byte'ın ortasına denk gelebilir (core takılması;
  normalde olmaz). Datasheet bu durumda "partial or aborted access" der (s.6); yarım byte'ın yazılıp
  yazılmadığı tanımsız (AÇIK SORU DS-5). README'de belirtilir.

**Test pattern IP**
- **Ö-10 LFSR tanımı (Faz 2 onayıyla değişti: byte başına 8 adım).** Tek adım (Fibonacci, sağa
  kaydırmalı, x^16+x^14+x^13+x^11+1'in standart 0xACE1 gerçeklemesi):
  `bit = s(0) xor s(2) xor s(3) xor s(5)`, `s ← bit & s(15 downto 1)`.
  Byte başına **8 adım** ilerlenir: `adım8` = tek adımın 8 kez açılmış kombinasyonel hali (tek clock).
  s_0 = seed (0 ise 0xACE1), s_{i+1} = adım8(s_i), bölgenin i. byte'ı = **s_{i+1}(7 downto 0)**
  (8 adım sonraki düşük byte). Gerekçe: tek adımda art arda byte'lar 7 biti paylaşır; 8 adımda her byte
  8 yeni bit içerir. Dizi **bölge başından** sayılır, BURST sınırlarında kesilmez; her yazma ve okuma
  geçişinde seed'den yeniden başlar. TB referansı aynı tanımı kullanır.
  WRITE_ONLY ve CHECK_CLEAR'da LFSR seçilirse iki koşuda aynı seed verilmelidir (README).
- **Ö-11 phase[2:0] kodlaması:** 0 IDLE, 1 P0 (INIT + status), 2 PATTERN_WRITE, 3 PATTERN_CHECK,
  4 CLEAR_WRITE, 5 CLEAR_CHECK, 6 DONE_OK, 7 FAIL/ERR/STOPPED. Ek debug: pat_cur[2:0] (o anki pattern).
- **Ö-12 test_err 0 = hata yok.** Bir koşuda yalnız ilk hata kodu tutulur.
- **Ö-13 first_fail_*:** yalnız koşunun ilk uyuşmazlığında yazılır; c_fail = 0 iken 0.
- **Ö-14 Bypass mux seçimi:** `bypass_sel` register'ı yalnız test IDLE **ve driver busy = 0** iken
  bypass girişinden güncellenir (ortada değişirse yok sayılır; driver üzerinde ext işlemi sürerken mux
  kesilmez). Test start'ı driver busy iken (ext işlemi sürüyorsa) yok sayılır. HAS_BYPASS = false ise
  mux ve ext_* portları sabit (ext_* çıkışları 0, girişleri kullanılmaz).
- **Ö-15 P0 karşılaştırması tam byte (0x00).** Bit 6,5,4,0 bellek işleyişini etkilemez (s.6) ama
  onaylı karar tam byte'ı ister: birisi status'a dokunmuşsa operatörün bilmesi istenir. Aynen uygulanır.
- **Ö-16 STATUS_FIX yolu:** WRSR 0x00 + RDSR. WP sabit high olduğundan SRWD = 1 olsa bile yazılabilir
  (Tbl 5 son satır). STATUS_FIX_FAIL yalnız arızalı çip / kart hatasında beklenir.
- **Ö-17 stop:** her driver işleminin done'ında kontrol edilir; INIT sırasında gelirse INIT + o işlem
  biter, sonra STOPPED. Bekleyen stop yeni start ile temizlenir.
- **Ö-18 WRITE_ONLY sonrası bellekte test verisi kalır** (kasıtlı, kalıcılık testi için); CHECK_CLEAR
  temizler. README'de belirtilir.

---

## D) Paket tabloları

Komut kodları (`spi_exec`, CLAUDE.md "Core kullanım kuralları"):
- CONFIG: `2002` (clk_div = CLK_DIV = 2), `2100` (mode 0: CPHA=0, CPOL=0, SDO idle 0), `2208` (word 8).
- CS aktif: `11FE` (CS_T = 1 → [9:8] = 01, desen CS_IDX=0 seçili). CS pasif: `11FF`.
- TRANSFER yalnız yazma k kelime: `01xx` (xx = k−1), yalnız okuma: `02xx`.
- SYNC: `30id` (id her pakette +1).
- Adres byte'ları: AH = `'0' & addr(14 downto 8)` (A15 = 0), AL = `addr(7 downto 0)`.
- Süre: launch (ilk komut kabulü) → SYNC, CS_T = 1, simülasyonda ölçüldü (`olcum_sonuc.txt`).
  READ/WRITE N byte: **T = 2,29 + 0,48·(N−1) + 0,02·(⌈N/256⌉−1) µs** (ölçümle birebir; 0,48 µs = 8 SCK,
  0,02 µs = her ek TRANSFER sınırında 2 clk boşluk).

### D.1 Temel paketler (bir CS çevrimi)
| Paket | spi_exec komut dizisi (hex) | sdo kelimeleri | sdi | SCK | Süre (µs) |
|---|---|---|---|---|---|
| WAKE | 2002 2100 2208 11FE **0100** 11FF 30id | AB | 0 | 8 | 0,83 |
| WREN | 2002 2100 2208 11FE **0100** 11FF 30id | 06 | 0 | 8 | 0,83 |
| WRDI | 2002 2100 2208 11FE **0100** 11FF 30id | 04 | 0 | 8 | 0,83 |
| RDSR | 2002 2100 2208 11FE **0100 0200** 11FF 30id | 05 | 1 | 16 | 1,33 |
| WRSR | 2002 2100 2208 11FE **0101** 11FF 30id | 01, sr_wdata | 0 | 16 | 1,31 |
| READ 1 | 2002 2100 2208 11FE **0102 0200** 11FF 30id | 03, AH, AL | 1 | 32 | 2,29 |
| READ 256 | … 11FE **0102 02FF** 11FF 30id | 03, AH, AL | 256 | 2072 | 124,69 |
| READ 257 | … 11FE **0102 02FF 0200** 11FF 30id | 03, AH, AL | 257 | 2080 | 125,19 |
| READ 32768 | … 11FE **0102 02FF×128** 11FF 30id (135 komut) | 03, AH, AL | 32768 | 262168 | 15 732,99 |
| WRITE 1 | … 11FE **0102 0100** 11FF 30id | 02, AH, AL, d0 | 0 | 32 | 2,29 |
| WRITE 256 | … 11FE **0102 01FF** 11FF 30id | 02, AH, AL, d0..d255 | 0 | 2072 | 124,69 |
| WRITE 257 | … 11FE **0102 01FF 0100** 11FF 30id | 02, AH, AL, d0..d256 | 0 | 2080 | 125,19 |
| WRITE 32768 | … 11FE **0102 01FF×128** 11FF 30id (135 komut) | 02, AH, AL, d0..d32767 | 0 | 262168 | 15 732,99 |

Genel kural (N byte): başlık TRANSFER'i `0102` (3 kelime: opcode + 2 adres), sonra ⌈N/256⌉ veri
TRANSFER'i: tam 256'lık parçalar `02FF`/`01FF`, kalan r byte `02(r−1)`/`01(r−1)`. sdo kelime sayısı
READ'de 3, WRITE'ta 3 + N. Beklenen sdi sayısı READ'de N, RDSR'de 1, diğerlerinde 0 (fazlası
UNEXPECTED_SDI, eksiği MISSING_SDI).

Yazma verisi: core'un 1 kelimelik SDO buffer'ı var; bir sonraki byte'ın 8 SCK (48 clk) içinde gelmesi
yeterli, aksi halde SCLK byte sınırında durur (s.5'e uygun) ve süre uzar.

### D.2 Driver işlemleri
Paketler arası driver ek yükü (SYNC → sonraki launch) RTL yazılmadan bilinmiyor: **tahmini 5 clk = 0,05 µs**
(RTL'de ölçülecek). İlk sütun ek yükle, parantez içi yalnız paketler.

| İşlem | Paket dizisi | sdo | sdi | Süre (µs) |
|---|---|---|---|---|
| INIT (reset sonrası ilk) | tPU bekle → WAKE → tRDP bekle → WREN → RDSR → WRDI → RDSR | AB · 06 · 05 · 04 · 05 | 0+0+1+0+1 | 805,40 (400 + 0,83 + 400 + 4,32) |
| INIT (yapısal hata sonrası) | WAKE → tRDP → WREN → RDSR → WRDI → RDSR | aynı | aynı | 405,40 |
| INIT (DO_WAKE = false, tPU dolmuş) | WREN → RDSR → WRDI → RDSR | 06 · 05 · 04 · 05 | 2 | 4,52 |
| RDSR | RDSR | 05 | 1 | 1,38 (1,33) |
| WRSR | WREN → WRSR → WRDI | 06 · 01 v · 04 | 0 | 3,12 (2,97) |
| READ 1 | READ 1 | 03 AH AL | 1 | 2,34 (2,29) |
| READ 256 | READ 256 | 03 AH AL | 256 | 124,74 (124,69) |
| READ 257 | READ 257 | 03 AH AL | 257 | 125,24 (125,19) |
| READ 32768 | READ 32768 | 03 AH AL | 32768 | 15 733,04 (15 732,99) |
| WRITE 1 | WREN → WRITE 1 → WRDI | 06 · 02 AH AL d · 04 | 0 | 4,10 (3,95) |
| WRITE 256 | WREN → WRITE 256 → WRDI | 06 · 02 AH AL d×256 · 04 | 0 | 126,50 (126,35) |
| WRITE 257 | WREN → WRITE 257 → WRDI | 06 · 02 AH AL d×257 · 04 | 0 | 127,00 (126,85) |
| WRITE 32768 | WREN → WRITE 32768 → WRDI | 06 · 02 AH AL d×32768 · 04 | 0 | 15 734,80 (15 734,65) |

En uzun tek işlem WRITE 32768: **15,73 ms** (onaylı kararda "~16 ms").
PROG_TO_CLKS = 1000 (10 µs): normal akışta en uzun handshake aralığı bir byte (0,48 µs) + paket başı
CS_T/CONFIG (< 0,3 µs) → 10 µs'lik eşik normal akışta tetiklenmez.

### D.3 Test pattern süreleri (32 KB, BURST = 256, INIT dahil)
| Koşu | Süre |
|---|---|
| **FULL, pattern ALL, 32768 byte** (P0 + 4 × [yaz + oku] + temizle [yaz + oku]) | **≈ 161,6 ms** (INIT hariç 160,8 ms) |
| FULL, tek pattern, 32768 byte | ≈ 65,1 ms |
| WRITE_ONLY, 32768 byte | ≈ 17,0 ms |
| CHECK_CLEAR, 32768 byte | ≈ 48,9 ms |
| Bilgi: FULL ALL, BURST = 32768 | ≈ 158,2 ms (BURST=256'nın maliyeti %2) |

FULL ALL için TB referansı: c_pass = 5 × 32768 = 163 840, c_fail = 0. Bir geçiş (32 KB yaz + oku) = 32,16 ms.
Simülasyonda bu koşu ≈ 16 M clock'tur (dakikalar mertebesinde).

---

## E) FSM taslakları

### E.1 Driver (mr25h256_drv)
**Ana FSM**
| State | Ne yapar | Geçiş |
|---|---|---|
| IDLE | busy=0. start → op/addr/len/sr_wdata latch, err temizle | READ/WRITE ise CHECK; RDSR/WRSR ise ready ? OP_DISPATCH : INIT_TPU |
| CHECK | len=0, len>32768, addr+len>32768 | hatalı → DONE (err 1); değilse ready ? OP_DISPATCH : INIT_TPU |
| INIT_TPU | tPU sayacı **ve tRDP sayacı (son WAKE'ten / rst_n'den)** dolana kadar bekle (CS high) (Faz 2) | DO_WAKE ? INIT_WAKE : INIT_WREN |
| INIT_WAKE | WAKE paketi (PKT alt FSM) | PKT bitti → INIT_TRDP |
| INIT_TRDP | tRDP sayacı dolana kadar bekle (CS high); sayaç WAKE bitince / WAKE'te hata olunca yeniden başlar (Faz 2) | → INIT_WREN |
| INIT_WREN | WREN paketi | → INIT_RDSR1 |
| INIT_RDSR1 | RDSR paketi; değer saklanır (Faz 2: WREN gönderildiği için WRDI her durumda gider, değerlendirme INIT_RDSR2'de) | → INIT_WRDI |
| INIT_WRDI | WRDI paketi | → INIT_RDSR2 |
| INIT_RDSR2 | RDSR; sr(1) = 0 ve RDSR1 xor RDSR2 = 0x02 olmalı (Ö-6); sr_rdata ← sr | değilse NODEV; ready ← 1 → OP_DISPATCH |
| NODEV | ready=0, err_code 2 | → DONE |
| OP_DISPATCH | op'a göre paket listesi | READ → OP_MAIN(READ); RDSR → OP_MAIN(RDSR); WRITE/WRSR → OP_WREN |
| OP_WREN | WREN paketi | → OP_MAIN |
| OP_MAIN | READ / RDSR / WRITE / WRSR paketi | READ/RDSR → DONE; WRITE/WRSR → OP_WRDI |
| OP_WRDI | WRDI paketi | → DONE |
| ERR_RST | yapısal hata: core_rst CORE_RST_CLKS clk, ready ← 0, err_code ← kod | → DONE |
| DONE | done 1 clk | → IDLE |

**PKT alt FSM** (her paket için; paket tipi, sdo kaynağı, beklenen sdi sayısı parametre):
| State | Ne yapar | Geçiş |
|---|---|---|
| P_CMD | komut listesini sırayla cmd/cmd_valid ile ver (CONFIG×3, CS aktif, TRANSFER'ler, CS pasif, SYNC id). İlk kabul = launch | SYNC komutu kabul → P_SYNC |
| P_SYNC | sync_valid bekle; id = beklenen ve sdi sayısı = beklenen | eşit → çağırana dön; yanlış id → ERR_RST (9); eksik sdi → ERR_RST (B) |

Paralel bloklar (P_CMD/P_SYNC boyunca):
- **SDO besleyici:** başlık byte'ları (opcode, AH, AL, WRSR verisi) sonra WRITE'ta wr_data akışı
  (1 byte'lık tampon; wr_ready = tampon boş ve kalan > 0). sdo_valid/sdo_ready.
- **SDI alıcı:** sdi_valid sayacı; READ'de rd_data/rd_valid/rd_last, RDSR'de sr yakalama; beklenmeyen
  sdi → ERR_RST (A).
- **İlerleme sayacı:** cmd/sdo/sdi/sync handshake'inde sıfır; driver wr_data bekliyorsa durur;
  PROG_TO_CLKS → ERR_RST (8).
- **Stall sayacı:** yalnız driver wr_data beklerken sayar; WR_STALL_CLKS → ERR_RST (5).
- **SYNC id sayacı:** her pakette +1.

### E.2 Test pattern (mr25h256_test_pattern)
Geçiş listesi (pass list) koşu başında moddan çıkarılır; her geçiş = (pattern, eylem ∈ {YAZ, OKU}):
- FULL, ALL: (55,Y)(55,O)(AA,Y)(AA,O)(ADDR,Y)(ADDR,O)(LFSR,Y)(LFSR,O)(CLR,Y)(CLR,O)
- FULL, tek pattern p: (p,Y)(p,O)(CLR,Y)(CLR,O)
- WRITE_ONLY: (p',Y)   CHECK_CLEAR: (p',O)(CLR,Y)(CLR,O)     (p' = ALL ise ADDR)

| State | Ne yapar | Geçiş |
|---|---|---|
| T_IDLE | busy=0; bypass mux aktif olabilir (Ö-14). start (driver busy=0 iken) → sayaçlar, test_result, test_err, first_fail_* sıfırlanır; mode/pattern/seed/bölge latch | geçersizse T_END (err 5); → T_P0 |
| T_P0 | driver'a RDSR (driver gerekirse INIT yapar) | drv err → T_END (3); sr = 0x00 → T_NEXT; sr ≠ 0: STATUS_FIX ? T_FIX_W : T_END (1) |
| T_FIX_W | driver WRSR 0x00 | drv err → T_END (3); → T_FIX_R |
| T_FIX_R | driver RDSR | drv err → (3); sr ≠ 0 → T_END (2); → T_NEXT |
| T_NEXT | stop bekliyorsa → T_END (4). Geçiş listesi bitti → T_END (başarı). Yeni geçiş: adres = başlangıç, kalan = len, generator (adres sayacı + LFSR) sıfırla | Y → T_WR; O → T_RD |
| T_WR | driver WRITE (addr, min(BURST, kalan)); wr_ready'de generator → wr_data | done: drv err → (3); stop → (4); kalan > 0 → T_WR; değilse T_NEXT |
| T_RD | driver READ; her rd_valid'de generator ile karşılaştır → c_pass / c_fail, ilk fail yakala | aynı geçişler |
| T_END | done 1 clk; test_result = (c_fail = 0 ve test_err = 0) | → T_IDLE |

---

### E.3 Faz 2 uygulama notları (onaylı kararlara ek; davranışı daraltmaz)
- **Varlık testi dört paketin hepsini gönderir**, sonra değerlendirir: RDSR1 tutmasa da WRDI gider
  (WREN gönderilmişse WEL açık kalmasın, onaylı kararın WRDI gerekçesiyle aynı). Kod ve ready aynı.
- **Bağımsız tRDP sayacı** (NEG koşusunda bulunan köşe durumu): WAKE paketinin CS'si kalktıktan sonra
  yapısal hata olursa (ör. WAKE'in SYNC'i yanlış) ilk tasarımda sonraki start'ın INIT'i ikinci WAKE'i
  tRDP dolmadan gönderiyordu (s.12 ihlali). Sayaç artık WAKE bitince, WAKE sırasında hata olunca ve
  rst_n'de yeniden başlar; INIT başlangıcı tPU ile birlikte onu da bekler. Varsayılanlarda
  (TPU_US = TRDP_US = 400) reset sonrası INIT süresi değişmez. Test: T14(b), mutation M13.
- **SDI_DELAY** generic'i yalnız `mr25h256_top`'tadır (core generic'i; driver'ın kullanmadığı bir değer).
  Driver generic listesi: CLKS_PER_US, CLK_DIV, CS_IDX, CS_T, DATA_WIDTH, TPU_US, DO_WAKE, TRDP_US,
  PROG_TO_CLKS, WR_STALL_CLKS, CORE_RST_CLKS.
- Yapısal hata byte ortasında core_rst'e denk gelirse (UNEXPECTED_SDI, PROGRESS_TIMEOUT) CS byte
  ortasında kalkar: modelde tamamlanan byte'lar yazılı, yarım byte yazılmaz (Ö-9, DS-5). T15 bunu
  SCK low iken enjeksiyonla kontrol eder. SCK high iken denk gelirse CS ↑ ile SCK ↓ aynı anda olur
  (tCSH = 0 ns, modelde ihlal); bu yalnız abort yolunda olur, normal akışta tCSH ≥ 70 ns.
- **Abort yolunda tCSH garanti değildir; yalnız core arızasında (yapısal hata / core_rst) olur**
  (Faz 3 kararı: driver değişikliği yok, core takılınca byte sınırı beklenemez). T15(c) bu durumu
  SCK high anında enjeksiyonla gösterir: kod A, tCSH ihlali = 1, yarım byte'lı CS +1 (açıkça beklenen).
- Test pattern IP (Faz 3): driver tarafı port grubu `mem_*` adını aldı (debug çıkışı `drv_err_code`
  onaylı adıyla çakışmasın diye). STATUS_FIX'in WRSR verisi sabit 0x00.

## F) Hata kodları

### F.1 Driver (err_code[3:0])
| Kod | Ad | Sınıf | Koşul | ready | core_rst | Kaynak |
|---|---|---|---|---|---|---|
| 0 | – | – | hata yok | – | – | – |
| 1 | CFG_RANGE | konfigürasyon | READ/WRITE'ta len = 0, len > 32768 veya addr + len > 32768. SPI işlemi yok | değişmez | hayır | s.10–11 rollover |
| 2 | NO_DEVICE | veri | INIT varlık testi: WREN sonrası WEL ≠ 1, WRDI sonrası WEL ≠ 0 veya iki RDSR WEL dışında farklı (Ö-6) | 0 | hayır | s.8, s.6 Tbl 3 |
| 5 | WR_UNDERRUN | yapısal | WRITE'ta WR_STALL_CLKS boyunca wr_valid yok | 0 | evet | s.5 (clock durabilir) |
| 8 | PROGRESS_TIMEOUT | yapısal | PROG_TO_CLKS boyunca core handshake'i yok | 0 | evet | core'un timeout'u yok |
| 9 | SYNC_ID | yapısal | beklenenden farklı SYNC id | 0 | evet | CLAUDE.md |
| A | UNEXPECTED_SDI | yapısal | beklenmeyen sdi_valid (sayı fazlası, sdi'siz pakette) | 0 | evet | CLAUDE.md |
| B | MISSING_SDI | yapısal | SYNC geldiğinde sdi sayısı eksik | 0 | evet | CLAUDE.md |
| 3,4,6,7,C–F | rezerve | | | | | |

### F.2 Test pattern IP (test_err[3:0])
| Kod | Ad | Koşul | SPI işlemi | Bellek durumu |
|---|---|---|---|---|
| 0 | – | hata yok | – | – |
| 1 | STATUS_NOT_DEFAULT | P0'da status ≠ 0x00, STATUS_FIX = false | yalnız RDSR (+ gerekirse INIT) | dokunulmadı |
| 2 | STATUS_FIX_FAIL | WRSR 0x00 sonrası RDSR ≠ 0x00 | INIT, RDSR, WRSR, RDSR | dizi dokunulmadı |
| 3 | DRV_ERR | driver err; drv_err_code = driver kodu | hataya kadar | test verisi kalabilir |
| 4 | STOPPED | stop; o anki driver işlemi biter | stop'a kadar | test verisi kalabilir |
| 5 | CFG_INVALID | mode = 11, pattern_sel ≥ 101, len = 0, len > 32768, start_addr + len > 32768 | yok | dokunulmadı |
| 6–F | rezerve | | | |

Karşılaştırma uyuşmazlıkları hata kodu değildir: c_fail artar, test devam eder, test_result = 0.

---

## G) Test planı

İki testbench (Faz 3):
- `tb/tb_mr25h256_drv.v`: `mr25h256_top` (netlist) + `mr25h256_model.v`. Driver testleri T01–T26.
- `tb/tb_mr25h256_test.v`: `mr25h256_test_top` (netlist) + model. Test IP testleri T30–T46.
Hata enjeksiyonu: model kancaları + HI8436'daki gibi top içindeki driver↔core sinyallerine force
(Icarus hierarchical force, Questa `$signal_force`). Her testte model ihlal sayaçları okunur: beklenen
ihlaller dışında hepsi 0 olmalı. Her işlem sonunda model WEL = 0 kontrol edilir (WRITE/WRSR'den sonra
WRDI gönderildiğinin kanıtı, model kötümser).
Koşular: varsayılan köşe tV = 5 ns ve 25 ns (bütün testler), NEG = 45 ns (beklenen fail), SDI_DELAY = 1
ek koşusu (T04, T06 alt kümesi). tPU/tRDP: T02 ve T30 gerçek 400 µs, diğerleri küçültülmüş (DUT generic
= model parametresi).

### G.1 Driver testleri
| Test | İçerik | Beklenen |
|---|---|---|
| T01 | Reset sonrası (clock varken / yokken) | spi_cs_n = 1, spi_wp_n = spi_hold_n = 1 reset anından itibaren; start'sız SPI trafiği yok; ready = 0 |
| T02 | İlk start (RDSR), **gerçek tPU = tRDP = 400 µs** | tPU dolmadan CS ↓ yok; WAKE; CS ≥ tRDP high; WREN-RDSR-WRDI-RDSR; ready = 1; sr_rdata = 0x00; ardından RDSR işlemi, tek done |
| T03 | WRSR / RDSR: 0x70 (bit 6..4), 0x0C (BP=11), 0x80 (SRWD, WP high), 0x00 | Model status = yazılan; her WRSR 3 ayrı CS çevrimi; sonra WEL = 0 |
| T04 | WRITE/READ uzunluklar 1, 2, 255, 256, 257, 511, 512, 513, rastgele adresler | Veri doğru; TRANSFER bölünmesi D.1 kuralına uygun; A15 = 0; CS byte sınırında |
| T05 | Bölge sonu: addr 0x7FFF len 1; addr 0x7F00 len 256 (addr+len = 32768) | Kabul; adres sarması yok (model 0x0000'a yazmaz) |
| T06 | Tek işlemde WRITE 32768 + READ 32768 | Tek CS aralığı; veri doğru; süre D.2 ile uyumlu |
| T07 | CFG_RANGE: len 0, len 32769, (0x7FFF, 2), (0x4000, 0x4001); RDSR/WRSR'de addr/len çöp | READ/WRITE: err 1, done, CS hiç düşmez, ready değişmez; RDSR/WRSR normal |
| T08 | busy iken start (4 op tipi) | yok sayılır |
| T09 | wr_valid gecikmeleri (< WR_STALL; byte arası rastgele, 50 µs'lik tek boşluk) | SCLK byte sınırında durur; veri doğru; err yok (PROG_TO tetiklenmez) |
| T10 | WR_UNDERRUN: N byte sonra wr_valid kesilir | err 5; core_rst CORE_RST_CLKS; CS ↑ byte sınırında; ready = 0; ilk N byte modelde yazılı; sonraki start: WAKE + varlık testi (tPU yok) + işlem başarılı |
| T11 | NO_DEVICE: model SO = Z (TB pull-up ve pull-down ayrı koşu), sabit 0, sabit 1 | err 2, ready = 0, hiçbir WRITE/WRSR paketi yok; sonraki start yeniden INIT |
| T12 | Model uykuda başlar: DO_WAKE = true / false | true: normal; false: NO_DEVICE (model "uykuda WAKE dışı komut" sayar, bu testte beklenen) |
| T13 | PROGRESS_TIMEOUT (sync_valid force 0 / cmd_ready force 0) | err 8; core_rst; CS ↑; ready = 0 |
| T14 | SYNC_ID (sync force yanlış id) | err 9 |
| T15 | UNEXPECTED_SDI (WRITE paketinde sdi_valid force 1 clk) | err A |
| T16 | MISSING_SDI (READ'de sdi_valid force 0) | err B |
| T17 | T13–T16 ve T10 sonrası start | INIT (WAKE + varlık testi) + işlem başarılı |
| T18 | Reset WRITE burst ortasında | CS anında ↑; tamamlanan byte'lar modelde; model "byte sınırı dışı CS ↑" = 1 (reset'te kaçınılmaz, beklenen); sonraki start tPU dahil tam INIT |
| T19 | Reset clock dururken | Çıkışlar clock'suz güvenli |
| T20 | 1 clock'luk reset | Aynı |
| T21 | Model power-cycle kancası (+ rst_n), uykudayken power-cycle dahil | WEL = 0, dizi ve status korunur, model tPU'yu yeniden uygular, driver ihlalsiz INIT; uykudaki çip power-cycle sonrası standby (s.12) |
| T22 | WEL kötümser model kanıtı: her WRITE/WRSR işleminden sonra model WEL | 0 (WRDI gönderildi) |
| T23 | Timing köşeleri: tV 5 ns ve 25 ns tüm testler; NEG 45 ns T04 | 5/25: geçer; 45: veri uyuşmazlığı yakalanır (beklenen fail) |
| T24 | Model timing kontrolleri tüm testlerde | fSCK, tWH/tWL, tCS, tCSS/tCSH, tSU/tH, mod algılama, tPU, tRDP, HOLD ihlali = 0 |
| T25 | Komut / CS yapısı: tek komutluk paketlerde fazla byte yok, READ/WRITE'ta adres 16 bit | model sayaçları 0 |
| T26 | SDI_DELAY = 1 koşusu (T04, T06) | geçer; B.1 penceresi |

### G.2 Test pattern IP testleri
| Test | İçerik | Beklenen (TB referansından) |
|---|---|---|
| T30 | **FULL, ALL, 32768 byte**, USE_CFG_PORTS = false, gerçek tPU/tRDP | c_pass = 5 × 32768, c_fail = 0, test_result = 1; bitince model dizisi tamamen CLEAR_VALUE; status 0x00, WEL 0 |
| T31 | FULL, her tek pattern (001–100), bölge 0x1234 / 700 byte (kısmi BURST) | c_pass = 2 × 700; LFSR seed 0 → 0xACE1 ve seed 0x1D2C |
| T32 | USE_CFG_PORTS true / false (DEF_* vs portlar) | doğru bölge; bölge dışı modelde değişmez |
| T33 | WRITE_ONLY → model power-cycle + rst_n → CHECK_CLEAR (ADDR ve LFSR) | 1. koşu: sayaçlar 0, test_result 1, modelde pattern; 2. koşu: c_pass = 2 × len, test_result 1, bölge temiz |
| T34 | CHECK_CLEAR yanlış pattern / yanlış seed | c_fail = referans, test_result 0, first_fail_* = referans; temizleme yine yapılır |
| T35 | Stuck-at kancası FULL ALL 64 B: stuck-at-0 ve stuck-at-1 × bit 0..7 (16 alt koşu, Faz 4 eki) | her alt koşuda c_fail ve first_fail_* referansla aynı, ilk hatada yalnız stuck bit farklı (karşılaştırıcının her biti) |
| T36 | Adres aliasing kancası (iki adres aynı hücre) | ADDR pattern yakalar (c_fail > 0, referansla birebir); yalnız 0x55 koşusu yakalayamaz (ADDR'nin gerekçesi) |
| T37 | Komutlar arası byte bozma kancası (yazma ile okuma arası) | c_fail = 1 (o geçişte), first_fail_* = bozulan adres |
| T38 | Status ≠ 0: BP=01 / SRWD=1 başlangıç; STATUS_FIX false / true | false: test_err 1, dizi yazılmaz; true: WRSR 0x00, test geçer |
| T39 | STATUS_FIX_FAIL: model kancası WRSR'yi yok sayar | test_err 2 |
| T40 | Driver hatası: model "çip yok"; force ile SYNC_ID | test_err 3, drv_err_code 2 / 9, test_result 0 |
| T41 | stop: INIT sırasında, yazma burst'ünde, okuma burst'ünde | o driver işlemi biter, test_err 4, sonra SPI yok |
| T42 | Geçersiz: mode 11, pattern 101/110/111, len 0, start+len > 32768 | test_err 5, CS hiç düşmez |
| T43 | busy iken start; ardışık iki koşu | yok sayılır; ikinci start sayaçları / test_result / first_fail'i sıfırlar |
| T44 | Bypass: IDLE + bypass = 1 → ext_* ile READ/WRITE/RDSR/WRSR; test sırasında bypass değişimi; ext işlemi sürerken test start | ext işlemleri driver'a geçer; test sırasında bypass yok sayılır; Ö-14 kuralları; HAS_BYPASS = false |
| T45 | Reset test ortasında | bütün çıkışlar reset değerinde, test_result 0 |
| T46 | Timing köşeleri: FULL küçük bölge tV 5 / 25 ns; NEG 45 ns | 5/25: test_result 1; 45: c_fail > 0, test_result 0 (beklenen) |

Ek doğrulama (CLAUDE.md): mutation (driver ≥ 4: WRDI atlama, A15 = 1, TRANSFER bölme sınırı ±1,
WEL kontrol biti; test IP ≥ 4: LFSR tap, adres artışı, c_fail artmaması, CLEAR geçişini atlama),
flop kontrolü (düz posedge flop ve türetilmiş async reset yok), Questa `.do`, SHA-256.

### G.3 İzlenebilirlik (datasheet kuralı → test)
| # | Datasheet kuralı | Referans | Test(ler) |
|---|---|---|---|
| R1 | Mod CS ↓ anındaki SCK seviyesinden; Mode 0'da SCK = 0 | s.6, s.5 Tbl 1 | T24, T25 |
| R2 | CS aralığı başına tek komut | s.6 | T03, T04, T25 |
| R3 | CS byte sınırında kalkmalı | s.6 | T04, T09, T10, T24 (T18: reset istisnası) |
| R4 | Opcode'lar 06/04/05/01/03/02/AB | s.6 Tbl 2 | T02–T06 |
| R5 | Status bit atamaları, fabrika 0x00, bit 6/5/4/0 serbest | s.6 Tbl 3 | T02, T03, T38 |
| R6 | BP blok koruması | s.7 Tbl 4 | T38 |
| R7 | WEL/SRWD/WP koruma modları | s.7 Tbl 5 | T03 (SRWD + WP high), T22, T38 |
| R8 | WREN WEL'i 1 yapar; WRDI ve power-up 0 yapar | s.8 | T02, T11, T21, T22 |
| R9 | WRSR için WEL = 1 gerekir; status kalıcı, WEL değil | s.9 | T03, T21 |
| R10 | READ: 16 bit adres, A14..A0, sıralı, rollover | s.10 Şekil 8 | T04, T05, T06, T07 |
| R11 | WRITE: aynı; arka arkaya yazma beklemesiz | s.11 Şekil 9 | T04, T05, T06, T07, T30 |
| R12 | Uykuda yalnız WAKE geçerli | s.12 | T12 |
| R13 | WAKE sonrası tRDP boyunca CS high | s.12 Şekil 11, s.18 | T02, T12, T24 |
| R14 | Uykudayken güç kesilirse standby | s.12 | T21 |
| R15 | tPU = 400 µs, CS seçimi yasak | s.16 Tbl 12, Şekil 14 | T02, T18, T21, T24 |
| R16 | fSCK ≤ 40 MHz, tWH/tWL ≥ 11 ns | s.17 Tbl 13 | T24 |
| R17 | tCS ≥ 40, tCSS/tCSH ≥ 10 ns | s.17 Tbl 13 | T24 |
| R18 | tSU/tH ≥ 5 ns | s.17 Tbl 13 | T24 |
| R19 | tV ≤ 10 ns (Grade 1), tHO ≥ 0 | s.17–18 Tbl 13 | T23, T26, T46 |
| R20 | SO, CS high iken Hi-Z | s.5 Tbl 1 | T11 (Z varyantları) |
| R21 | Clock her an durdurulabilir | s.5 Tbl 1 | T09 |
| R22 | HOLD geçişleri yalnız CS low iken (bizde HOLD sabit 1) | s.5 Tbl 1, Şekil 16 | T01, T24 |
| R23 | WP low status yazmayı engeller (bizde WP sabit 1) | s.5 Tbl 1, s.7 | T01, T03, T38 |
| R24 | VDD Grade 1 3,0–3,6 V, VIH/VIL | s.14 Tbl 7 | kart (K-4), test yok |

---

## H) AÇIK SORULAR

### Datasheet (Everspin'e veya kart denemesiyle)
| # | Soru | Etki / varsayım |
|---|---|---|
| DS-1 | **Uyanık çipe WAKE (ABh)** gönderilirse ne olur? Datasheet yalnız uykudan çıkışı tanımlar (s.12). | Varsayım: zararsız, tRDP beklenir. Kartta denenecek (DO_WAKE generic) |
| DS-2 | WRITE / WRSR komutu bittiğinde WEL sıfırlanıyor mu? s.8 yalnız power-up ve WRDI der. | Driver her durumda WRDI gönderir (onaylı); model kötümser |
| DS-3 | tDIS (output disable) yalnız "Min 12 ns" verilmiş (s.18). Max mı olmalı? | Hat paylaşılmadığı için etkisiz (sonraki CS ↓ ≥ 190 ns) |
| DS-4 | tCSH referans kenarı: Şekil 15'te son SCK ↓ gibi; metinde tanım yok (s.17, s.19). | İki yorumda da ≥ 70 ns (CS_T = 1) |
| DS-5 | CS bir byte'ın ortasında kalkarsa (s.6 "partial or aborted accesses") yarım byte yazılır mı, önceki tam byte'lar korunur mu? | Yalnız PROGRESS_TIMEOUT / reset yolunda; README'de belirtilir |
| DS-6 | Metin "table 2.2/2.3/2.4" ve "Figure 4.1/4.2" diyor (s.6, s.15); numaralar tablo listesiyle uyuşmuyor. | Tbl 3/4/5 ve Şekil 12/13 olarak yorumlandı |
| DS-7 | Status bit 0: "not written by the memory" (s.7) ama "can be user modified" (s.6). WRSR ile 1 yazılırsa RDSR 1 mi döner? | Model: yazılan değer okunur. P0 tam byte karşılaştırdığı için önemli değil |

### Kart tarafı
| # | Soru | Varsayılan / gerekçe |
|---|---|---|
| K-1 | `rst_n`, MRAM VDD'si 3,0 V'a (Grade 1 VDD min) ulaştıktan **sonra** mı kalkıyor? MRAM, FPGA I/O bankasıyla aynı 3,3 V hattında mı? | Varsayım evet; tPU `rst_n`'den sayılır (TPU_US = 400). MRAM beslemesi geç gelebiliyorsa TPU_US artırılmalı |
| K-2 | MISO hattında pull-up / pull-down var mı? | NO_DEVICE okuması buna bağlı (0xFF / 0x00 / yüzen). TB üç durumu da test eder (T11) |
| K-3 | SCK ve MISO iz uzunlukları, Libero I/O gecikmeleri (t_CO, t_IN) ve kısıt dosyası (set_input/output_delay) | MISO bütçesi SDI_DELAY = 0'da 30 ns (tV hariç). Varsayım ≈ 10 ns toplam → ≈ 20 ns marj |
| K-4 | MRAM VDD değeri (3,3 V?) ve FPGA bankasının I/O standardı (LVCMOS33?) | Grade 1 için 3,0–3,6 V (s.14 Tbl 7); VIH ≥ 2,2 V → LVCMOS25 çıkış marjinal olabilir |
| K-5 | WP ve HOLD pull-up değerleri; FPGA konfigürasyonu sırasında bu pinler tri-state mi? HOLD başka bir yere bağlı mı? | FPGA reset'ten itibaren '1' sürer; konfigürasyon sırasında pull-up tutar |
| K-6 | Karttaki parça kesin MR25H256AMDF mi (A revizyonu, Grade 1)? | tV = 10 ns, VDD 3,0–3,6 V buna göre |
| K-7 | **MRAM'de korunması gereken bir veri var mı** (kalibrasyon, seri no, başka bir sistemin kaydı)? Test bölgeyi tamamen yazar, sonra CLEAR_VALUE ile siler | Onaylı karar: kalıcı veri yok. Varsa DEF_START_ADDR / DEF_LEN ile bölge daraltılmalı |
| K-8 | SCK / SI kenar süreleri ≤ 50 ns (Tbl 13 tRI/tRF), seri sonlandırma var mı? | FPGA çıkışıyla rahat sağlanır varsayımı |
| K-9 | Kalıcılık testi için MRAM'in gücü ayrı kesilebiliyor mu, yoksa yalnız bütün kart mı? FPGA yeniden yüklenirken MRAM beslemesi kalıyor mu? | WAKE'in gerekip gerekmediği (A.6) ve WRITE_ONLY → CHECK_CLEAR akışı buna bağlı |
| K-10 | Test sonuçları (c_pass, c_fail, first_fail_*) UART/sequencer tarafına nasıl okunacak? CNT_W = 32 yeterli mi? | FULL ALL'da c_pass = 163 840 (18 bit) |

---

## Ek: Ölçüm dosyaları
- `docs/analiz/tb_meas.v`: ölçüm TB'si (RTL değil, test değil), `spi_exec` netlist'i + basit MR25H256 slave.
- `docs/analiz/run_olcum.sh`: CS_T = 0/1 paket listesi + SDI_DELAY 0/1/2 için SO_DLY taraması (~75 s).
- `docs/analiz/olcum_sonuc.txt`: çıktı.
- `docs/analiz/sure_hesap.py` → `sure_sonuc.txt`: D.2/D.3 süreleri (paket formülü ölçümle assert edilir).
