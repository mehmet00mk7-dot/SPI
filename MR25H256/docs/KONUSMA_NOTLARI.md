# MR25H256A driver + test pattern IP: konuşma notları

Diyagramlar: `docs/mr25h256_blok_diyagram.drawio` (7 sayfa). Ayrıntı: `docs/ANALIZ.md`, `README.md`,
`sim/SONUCLAR.txt`.

## 60 saniyelik özet
"Kartta bir Everspin MR25H256A var: 32 KB seri SPI MRAM, Grade 1. Bu MRAM'de kalıcı bir şey saklamıyoruz;
amacımız kart testi. İki IP yazdık. Birincisi generic bir driver: READ, WRITE, RDSR, WRSR. INIT'i kendisi
yapıyor (400 µs power-up beklemesi, uyku ihtimaline karşı WAKE ve tRDP, varlık testi). Her WRITE'ı WREN ve
WRDI ile sarıyor, böylece write-enable açık kalmıyor. Adres sarmasını engelliyor, hataları kodlarla bildiriyor.
İkincisi bunun önüne takılan test IP'si. Bölgeyi 0x55, 0xAA, adrese özgü ve LFSR pattern'leriyle yazıp
okuyor, her byte'ı karşılaştırıp c_pass / c_fail sayıyor. Sonunda bölgeyi 0x00 ile temizleyip doğruluyor.
32 KB'lık tam test 161,5 ms sürüyor. Kalıcılık testi için iki adımlı mod var: yaz, gücü kes, kontrol et
ve temizle. Doğrulama datasheet'e göre yazdığımız modele karşı yapıldı: driver 25 test, test IP 18 test,
iki MISO köşesinde geçti. Negatif köşede testler hatayı yakalıyor. 24 mutation'ın hepsi yakalandı,
netlist'te reset'siz flop yok. Henüz yapılmayanlar: Questa koşusu, Libero sentezi ve gerçek kartta test."

## Bölüm bölüm anlatım

### 1. Entegre (ANALIZ.md A, diyagram sayfa 1)
- 32K × 8, SPI Mode 0/3, ≤ 40 MHz (s.5–6, s.17). Yazma gecikmesi yok, sayfa/sektör yok, **erase yok** (s.6 Tbl 2, s.11).
- Fabrika içeriği tanımsız. Yalnız status register fabrikada 0x00 (s.6). Bu yüzden "default'a dönmek" =
  bölgeye 0x00 yazıp doğrulamak.
- Status: SRWD, BP1/BP0, WEL (s.6 Tbl 3). Korumalı bölgeye ya da WEL = 0 iken yazma **sessizce yok sayılır**
  (s.7 Tbl 4–5). Test IP'nin önce status'a bakmasının nedeni bu.
- Her CS aralığında tek komut, CS byte sınırında kalkmalı (s.6).
- Power-up tPU 400 µs (s.16). WAKE sonrası tRDP 400 µs boyunca CS high (s.12, s.18).

### 2. Zamanlama (sayfa 7, ANALIZ.md B)
- 100 MHz, CLK_DIV = 2 → 16,67 MHz. tCSS 120 ns, tCSH 100/70 ns, tCS ≥ 190 ns, tWH/tWL 30 ns.
  Hepsi datasheet min değerlerinin çok üstünde.
- MISO: core SCK ↓ + 40 ns'de örnekliyor. tV en fazla 10 ns olduğundan kart + FPGA I/O için 30 ns
  bütçe kalıyor. Simülasyonda taradık: 39 ns doğru, 40 ns hatalı.
- CS_T = 1 seçtik: CS_T = 0'da "son SCK ↓ → CS ↑" marjı sıfır oluyor.

### 3. Driver (sayfa 3, 4)
- Bir paket = bir CS çevrimi = bir SPI komutu. Komut dizisi: CONFIG ×3, CS aktif, başlık, ≤ 256
  kelimelik veri parçaları, CS pasif, SYNC.
- WRITE = WREN + WRITE + WRDI (ayrı CS'ler). Datasheet WEL'in WRITE sonrası sıfırlandığını söylemiyor (DS-2).
  Model bilerek kötümser: WEL açık kalıyor, böylece testler WRDI'nin gerçekten gittiğini kanıtlıyor.
- INIT: tPU → WAKE → tRDP → WREN, RDSR (WEL = 1?), WRDI, RDSR (WEL = 0?). İki RDSR WEL dışında aynı
  olmalı (Ö-6): yüzen bir MISO'yu yakalar.
- tRDP sayacı bağımsız: WAKE'ten sonra hata olup hemen yeniden start gelirse ikinci WAKE yine tRDP'yi
  bekliyor. Bunu NEG koşusundaki bir model ihlali sayesinde bulduk ve düzelttik.
- Hatalar: 1 aralık, 2 çip yok, 5 yazma verisi gelmedi, 8 ilerleme yok, 9/A/B core protokolü.
  Yapısal hatada core reset'lenir, sonraki start yeniden INIT yapar.

### 4. Test pattern IP (sayfa 5, 6)
- Mod: FULL (pattern'ler + temizleme), WRITE_ONLY, CHECK_CLEAR. Her geçiş bölgenin tamamını yazar
  veya okur. Byte byte yaz-oku yapmıyoruz, çünkü bu adres hatasını gizler.
- Pattern'ler: 0x55/0xAA komşu bit kısa devresi için. ADDR adrese özgü, adres hatası ve aliasing için.
  LFSR byte başına 8 adım, her byte 8 yeni bit getiriyor.
- Çıkışlar: c_pass, c_fail, test_result (tek fail = 0), first_fail_addr/exp/act, phase, test_err.
- Bypass: test boştayken sequencer ext_* portlarıyla driver'ı doğrudan kullanabilir.

### 5. Kalıcılık testi (README "Kartta kalıcılık testi")
WRITE_ONLY (ADDR) → kartın gücünü kes → aç → CHECK_CLEAR. Sonuç: c_fail = 0, test_result = 1 ve bölge 0x00.

### 6. Doğrulama (SONUCLAR.txt)
- GHDL synth netlist'i + Icarus. Datasheet'e göre yazdığımız MR25H256 modeli: protokol, koruma, uyku,
  bütün AC kontrolleri, hata kancaları (çip yok, stuck-at, aliasing, byte bozma, power-cycle).
- Driver 25 test, test IP 18 test (T35'te 16 alt koşu: stuck-at-0/1 × bit 0..7). tV 5 ve 25 ns,
  SDI_DELAY = 1. NEG 45 ns'de testler hatayı yakalıyor.
- Beklenen sayıları TB kendi referansından hesaplıyor, sabit sayı yok.
- Mutation: driver 13 + N1, test IP 11 + TN1, hepsi yakalandı. Flop kontrolü temiz.

## Ezber sayılar
| | |
|---|---|
| SCLK | 16,67 MHz (CLK_DIV 2) |
| MISO penceresi | SCK ↓ + 40 ns (tV + kart < 40 ns) |
| READ/WRITE N byte | 2,29 + 0,48·(N−1) µs (+0,02 µs / 256'lık parça) |
| WRITE 256 (WREN+WRITE+WRDI) | 126,5 µs |
| WRITE / READ 32768 | 15,73 ms |
| RDSR / WRSR | 1,35 / 3,02 µs |
| INIT (reset sonrası) | ~806 µs (tPU 400 + tRDP 400) |
| 32 KB FULL ALL | **161,536 ms**, c_pass 163 840 |
| Flop | test_top 112 grup / 675 bit, hepsi rst_n (core: p_core_resetn) |

## Gelebilecek sorular

**S: Neden erase yok, test sonunda bellek ne oluyor?**
C: Datasheet'te erase ya da fabrika ayarı komutu yok (s.6 Tbl 2). Fabrika içeriği de tanımsız. FULL mod
bölgeyi CLEAR_VALUE (0x00) ile yazıp geri okuyarak doğruluyor. WRITE_ONLY bilerek veri bırakıyor; stop,
sürücü hatası ve WR_UNDERRUN'da da test verisi kalabiliyor.

**S: Neden her WRITE'tan sonra WRDI?**
C: Datasheet WEL'i yalnız WRDI ve power-up'ın sıfırladığını söylüyor (s.8). WEL açık kalırsa hattaki bir
gürültü belleğe yazabilir. Maliyeti 0,83 µs.

**S: WAKE'i neden her INIT'te gönderiyorsunuz?**
C: Önceki bir tasarım çipi uyutmuş ve güç kesilmemiş olabilir. Uykuda yalnız WAKE geçerli (s.12). Uyanık
çipe WAKE'in etkisi datasheet'te yok (DS-1); kartta denenecek, gerekirse DO_WAKE = false yapılır.

**S: 0x55/0xAA neden yetmiyor?**
C: Adres hatasını göremez. Bir adres başka bir hücreye gidiyorsa her ikisine de aynı değer yazılır ve
aynı değer okunur. T36'da gösterdik: aliasing'de 0x55/0xAA geçiyor, ADDR ve LFSR yakalıyor.

**S: Karşılaştırıcının her bitinin çalıştığını nereden biliyoruz?**
C: T35'te stuck-at-0 ve stuck-at-1, bit 0..7 için ayrı ayrı koşuyor (16 alt koşu). Her birinde c_fail ve
first_fail referansla aynı, ilk hatada yalnız o bit farklı. "Bit 7 maskeleme" mutant'ı bu testle yakalanıyor.

**S: Status 0x00 değilse ne oluyor?**
C: Varsayılanda (STATUS_FIX = false) test_err 1 ile duruyor ve hiç yazmıyor. Birisi BP koymuşsa yazmalar
sessizce yok sayılacağı için operatörün bilmesi gerekir. STATUS_FIX = true ise WRSR 0x00 yazıp doğruluyor.
WP sürekli 1 olduğundan SRWD = 1 iken de çalışıyor (Tbl 5).

**S: Kartta MISO gecikmesi büyükse?**
C: SDI_DELAY generic'i örnekleme anını 10 ns adımlarla kaydırıyor (alt küme testi SDI_DELAY = 1 ile geçti).
Kart ölçüleri gelince (K-3) karar verilir.

**S: Bir hata byte'ın ortasına denk gelirse?**
C: Core reset CS'yi hemen kaldırıyor. Tamamlanan byte'lar yazılı kalıyor, yarım byte yazılmıyor (modelde;
datasheet "partial/aborted access" diyor, DS-5). Bu yolda tCSH garanti değil, ama yalnız core arızasında
olur (T15(c)).

**S: Reset sonrası ne kadar beklenir?**
C: Driver tPU'yu rst_n kalkışından sayar (400 µs). rst_n'nin MRAM VDD'si 3,0 V'a ulaştıktan sonra kalktığını
varsayıyoruz (K-1).

## Söyleme / söyle
- "MRAM test edildi" deme → "modele karşı simülasyonda doğrulandı; kart testi henüz yok" de.
- "Datasheet'e tam uygun" deme → "AC tablo kontrolleri modelde 0 ihlal; açık sorular DS-1..DS-7" de.
