#!/usr/bin/env python3
# ============================================================================
# gen_drawio.py  -  MR25H256A driver + test pattern IP blok diyagramı üretici
#
# Çıktı: docs/mr25h256_blok_diyagram.drawio (draw.io / diagrams.net, 7 sayfa)
#   1  Sistem zinciri            : UART Master -> ... -> test IP -> driver -> spi_exec -> MR25H256A
#   2  mr25h256_test_top         : üst seviye bağlantılar, reset yolu, pinler
#   3  mr25h256_drv              : driver iç blokları
#   4  Driver FSM                : control FSM (p_ctrl) + packer özeti
#   5  mr25h256_test_pattern     : test IP iç blokları
#   6  Test FSM                  : p_test
#   7  Paket zamanlaması         : READ bit seviyesi, WRITE / RDSR / WRSR / INIT dizileri
# Altyapı (Page, ortogonal kenarlar, SVG önizleme) HI8436/docs/gen_drawio.py'den kopyalandı (HI8436
# dosyası değiştirilmedi).
# Renkler: turuncu = bizim RTL (MR25H256), teal = ortak core (common/rtl/async),
# gri = dış dünya / bu çalışmanın dışı, mor = FSM durumu, kırmızı kesikli = reset yolu.
#
# Kullanım: python3 -I docs/gen_drawio.py [--preview DIR]
# ============================================================================
import html
import os
import re
import sys
from xml.sax.saxutils import quoteattr

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'mr25h256_blok_diyagram.drawio')

# ---------------------------------------------------------------- stiller
_BOX = 'whiteSpace=wrap;html=1;align=center;verticalAlign=top;spacingTop=4;fontSize=11;'
_MID = 'whiteSpace=wrap;html=1;align=center;verticalAlign=middle;fontSize=11;'
S_OURS = 'rounded=1;arcSize=6;fillColor=#ffe6cc;strokeColor=#d79b00;' + _BOX
S_HI = 'rounded=1;arcSize=6;fillColor=#ffe6cc;strokeColor=#d79b00;strokeWidth=3;' + _BOX
S_CORE = 'rounded=0;fillColor=#b0e3e6;strokeColor=#0e8088;' + _BOX
S_EXT = 'rounded=0;fillColor=#f5f5f5;strokeColor=#666666;fontColor=#333333;' + _BOX
S_EXT_HI = 'rounded=0;fillColor=#f5f5f5;strokeColor=#d79b00;strokeWidth=3;fontColor=#333333;' + _BOX
S_RST = 'rounded=1;arcSize=6;fillColor=#ffe6cc;strokeColor=#b85450;' + _BOX
S_GRP = ('rounded=0;fillColor=none;strokeColor=#999999;dashed=1;align=left;verticalAlign=top;'
         'spacingLeft=8;spacingTop=4;whiteSpace=wrap;html=1;fontSize=12;')
S_NOTE = ('shape=note;size=12;whiteSpace=wrap;html=1;fillColor=#ffffff;strokeColor=#999999;'
          'align=left;verticalAlign=top;spacingLeft=6;spacingTop=2;fontSize=11;')
S_STATE = ('rounded=1;arcSize=40;whiteSpace=wrap;html=1;fillColor=#e1d5e7;strokeColor=#9673a6;'
           'fontStyle=1;fontSize=11;align=center;verticalAlign=middle;')
S_DEC = 'rhombus;fillColor=#ffe6cc;strokeColor=#d79b00;' + _MID
S_BUS = 'rounded=0;fillColor=#ffffff;strokeColor=#333333;' + _MID + 'fontSize=10;'
S_BUSO = 'rounded=0;fillColor=#ffe6cc;strokeColor=#d79b00;' + _MID + 'fontSize=10;'
S_TEXT = 'text;html=1;align=left;verticalAlign=top;whiteSpace=wrap;fontSize=11;'
S_TEXTC = 'text;html=1;align=center;verticalAlign=middle;whiteSpace=wrap;fontSize=10;'
S_TITLE = 'text;html=1;align=left;verticalAlign=top;fontSize=18;fontStyle=1;'
S_EDGE = ('edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;endArrow=block;endFill=1;endSize=6;'
          'labelBackgroundColor=#ffffff;fontSize=10;')
S_EDGE_RST = S_EDGE + 'strokeColor=#b85450;dashed=1;fontColor=#b85450;'
S_WAVE = 'rounded=0;html=1;endArrow=none;strokeWidth=2;strokeColor=#333333;'
S_DIM = 'rounded=0;html=1;endArrow=open;startArrow=open;endSize=5;startSize=5;strokeColor=#b85450;fontColor=#b85450;fontSize=10;labelBackgroundColor=#ffffff;'


def lab(title, *lines):
    """Kutu etiketi: kalın başlık + küçük satırlar (HTML, metin escape edilir)."""
    t = '<b>' + html.escape(title) + '</b>'
    if lines:
        t += '<br><font style="font-size:10px">' + '<br>'.join(html.escape(l) for l in lines) + '</font>'
    return t


class Page:
    def __init__(self, name, w, h):
        self.name, self.w, self.h = name, w, h
        self.cells = []      # draw.io mxCell XML'leri
        self.boxes = {}      # id -> (x, y, w, h, style, label)
        self.paths = []      # (noktalar, etiket, stil, lpos)
        self.n = 0

    def _id(self):
        self.n += 1
        return f'c{self.n}'

    def box(self, label, x, y, w, h, style):
        cid = self._id()
        self.boxes[cid] = (x, y, w, h, style, label)
        self.cells.append(
            f'<mxCell id="{cid}" value={quoteattr(label)} style={quoteattr(style)} vertex="1" parent="1">'
            f'<mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
        return cid

    def text(self, label, x, y, w, h, style=S_TEXT):
        return self.box(label, x, y, w, h, style)

    def _rel(self, cid, pt):
        x, y, w, h = self.boxes[cid][:4]
        rx, ry = (pt[0] - x) / w, (pt[1] - y) / h
        on_edge = (rx in (0, 1) and 0 <= ry <= 1) or (ry in (0, 1) and 0 <= rx <= 1)
        assert on_edge, f'{self.name}: nokta {pt} kutunun ({x},{y},{w},{h}) kenarında değil'
        return round(rx, 4), round(ry, 4)

    def path(self, src, tgt, pts, label='', style=S_EDGE, lpos=0.0):
        """pts[0] kaynak kutunun, pts[-1] hedef kutunun kenarında; aradakiler köşe noktaları."""
        for a, b in zip(pts, pts[1:]):
            assert a[0] == b[0] or a[1] == b[1], f'{self.name}: orthogonal değil {a} -> {b}'
        ex, ey = self._rel(src, pts[0])
        nx, ny = self._rel(tgt, pts[-1])
        st = style + f'exitX={ex};exitY={ey};exitDx=0;exitDy=0;entryX={nx};entryY={ny};entryDx=0;entryDy=0;'
        mid = ''.join(f'<mxPoint x="{a}" y="{b}"/>' for a, b in pts[1:-1])
        geo = f'<Array as="points">{mid}</Array>' if mid else ''
        val = html.escape(label, quote=False).replace('\n', '<br>')
        cid = self._id()
        self.cells.append(
            f'<mxCell id="{cid}" value={quoteattr(val)} style={quoteattr(st)} edge="1" parent="1" '
            f'source="{src}" target="{tgt}"><mxGeometry x="{lpos}" relative="1" as="geometry">{geo}'
            f'</mxGeometry></mxCell>')
        self.paths.append((pts, label, style, lpos))

    def line(self, pts, style=S_WAVE, label=''):
        """Kutusuz çizgi (dalga şekli / ölçü oku): sourcePoint -> köşeler -> targetPoint."""
        mid = ''.join(f'<mxPoint x="{a}" y="{b}"/>' for a, b in pts[1:-1])
        geo = f'<Array as="points">{mid}</Array>' if mid else ''
        val = html.escape(label, quote=False).replace('\n', '<br>')
        cid = self._id()
        (sx, sy), (tx, ty) = pts[0], pts[-1]
        self.cells.append(
            f'<mxCell id="{cid}" value={quoteattr(val)} style={quoteattr(style)} edge="1" parent="1">'
            f'<mxGeometry relative="1" as="geometry"><mxPoint x="{sx}" y="{sy}" as="sourcePoint"/>'
            f'<mxPoint x="{tx}" y="{ty}" as="targetPoint"/>{geo}</mxGeometry></mxCell>')
        self.paths.append((pts, label, style, 0.0))

    def xml(self, idx):
        return (f'<diagram id="page{idx}" name={quoteattr(self.name)}>'
                f'<mxGraphModel dx="1400" dy="900" grid="1" gridSize="10" guides="1" tooltips="1" '
                f'connect="1" arrows="1" fold="1" page="1" pageScale="1" pageWidth="{self.w}" '
                f'pageHeight="{self.h}" math="0" shadow="0"><root><mxCell id="0"/>'
                f'<mxCell id="1" parent="0"/>{"".join(self.cells)}</root></mxGraphModel></diagram>')


def legend(p, x, y):
    mid = 'verticalAlign=middle;'
    p.box('<b>Açıklama</b>', x, y, 250, 170, S_GRP)
    p.box('bizim RTL (MR25H256)', x + 10, y + 30, 230, 22, S_OURS.replace('verticalAlign=top;', mid))
    p.box('ortak core (common/rtl/async)', x + 10, y + 58, 230, 22, S_CORE.replace('verticalAlign=top;', mid))
    p.box('dış dünya / bu işin dışı', x + 10, y + 86, 230, 22, S_EXT.replace('verticalAlign=top;', mid))
    p.box('FSM durumu', x + 10, y + 114, 230, 22, S_STATE)
    p.text('<font color="#b85450">- - - &gt;  reset yolu</font>', x + 14, y + 140, 220, 20)



pages = []

# ============================================================================
# SAYFA 1: sistem zinciri
# ============================================================================
p = Page('1 - Sistem zinciri', 1720, 900)
pages.append(p)
p.text('Sistem zinciri: CPU\'suz FADEC kart testi (Microchip PolarFire), MR25H256A SPI MRAM', 30, 16, 1300, 30, S_TITLE)
p.text('Board test tarafı blokları düz sinyallerle sürer (start, stop, ayarlar); sonuç düz sinyal döner. AXI yok. '
       'Kalın çerçeve = bu çalışma (MR25H256). SPI hattı yalnız MRAM\'e ait: arbiter yok, gnt = \'1\'.', 30, 48, 1600, 22)
uart = p.box(lab('UART Master'), 30, 150, 150, 90, S_EXT)
ic1 = p.box(lab('Interconnect 1'), 220, 150, 150, 90, S_EXT)
seq = p.box(lab('Sequencer', 'start / stop / ayarlar', 'sonuçları toplar'), 410, 150, 150, 90, S_EXT)
ic2 = p.box(lab('Interconnect 2'), 600, 150, 150, 90, S_EXT)
p.box('<b>mr25h256_test_top</b> (bu repo, MR25H256/)', 790, 90, 680, 260, S_GRP)
tp = p.box(lab('mr25h256_test_pattern', 'P0 status, pattern yaz / oku', 'karşılaştır, temizle', 'bypass mux'), 815, 150, 210, 110, S_HI)
dv = p.box(lab('mr25h256_drv', 'INIT, WREN/WRDI', 'READ/WRITE/RDSR/WRSR', 'hata yönetimi'), 1065, 150, 200, 110, S_HI)
sx = p.box(lab('spi_exec', 'common/rtl/async', 'SCLK 16,67 MHz', 'Mode 0'), 1300, 150, 150, 110, S_CORE)
mr = p.box(lab('MR25H256A', '32K x 8 SPI MRAM', 'AEC-Q100 Grade 1', '(MR25H256AMDF)'), 1530, 150, 170, 110, S_EXT_HI)
p.path(uart, ic1, [(180, 195), (220, 195)])
p.path(ic1, seq, [(370, 195), (410, 195)])
p.path(seq, ic2, [(560, 195), (600, 195)])
p.path(ic2, tp, [(750, 195), (815, 195)])
p.path(tp, dv, [(1025, 205), (1065, 205)], 'mem_*')
p.path(dv, sx, [(1265, 205), (1300, 205)])
p.path(sx, mr, [(1450, 205), (1530, 205)], 'CS SCK\nSI SO')
p.box('<b>Kapsam</b><br>mr25h256_drv: generic bellek erişimi (belleğin nasıl kullanıldığını bilmez).<br>'
      'mr25h256_test_pattern: kart testi (yaz, oku, karşılaştır, temizle). MRAM\'de kalıcı bir şey '
      'saklanmaz; test sonunda bölge CLEAR_VALUE (0x00) ile temizlenir. Datasheet\'te erase komutu yok (s.6 Tbl 2).',
      30, 300, 700, 110, S_NOTE)
p.box('<b>İleride</b>: sequencer driver\'ı doğrudan kullanabilir: test IDLE iken bypass = 1, ext_* portları '
      'driver\'ın sistem tarafına bağlanır (Ö-14). Test çalışırken bypass ve ext_start yok sayılır.',
      30, 430, 700, 70, S_NOTE)
p.box('<b>Pinler</b> (s.5 Tbl 1): spi_cs_n (kartta pull-up), spi_sclk, spi_mosi (SI), spi_miso (SO), '
      'spi_wp_n = spi_hold_n = \'1\' (reset anından itibaren sabit; kartta pull-up). VDD 3,0-3,6 V (Grade 1, s.14 Tbl 7).',
      790, 380, 680, 70, S_NOTE)
legend(p, 30, 560)

# ============================================================================
# SAYFA 2: mr25h256_test_top
# ============================================================================
p = Page('2 - mr25h256_test_top', 1760, 960)
pages.append(p)
p.text('mr25h256_test_top: kart test top\'u (test IP + mr25h256_top)', 30, 16, 1200, 30, S_TITLE)
p.text('100 MHz tek clock, async aktif-düşük rst_n (reset synchronizer\'dan). Core reset\'i p_core_resetn flop\'undan '
       '(rst_n ile async clear, D = not core_rst). Türetilmiş async reset yok.', 30, 48, 1600, 22)
sysb = p.box(lab('Sistem tarafı', '(sequencer / UART,', 'clk ile senkron)'), 30, 110, 180, 620, S_EXT)
p.box('<b>mr25h256_test_top</b>', 280, 80, 1160, 800, S_GRP)
ut = p.box(lab('u_test : mr25h256_test_pattern', 'Test FSM, geçiş listesi', 'generator (adres + LFSR)',
               'karşılaştırıcı, sayaçlar', 'bypass mux (IDLE\'da)'), 320, 140, 300, 300, S_HI)
p.box('<b>u_mem : mr25h256_top</b>', 690, 110, 720, 640, S_GRP)
ud = p.box(lab('u_drv : mr25h256_drv', 'Control FSM, packer', 'SDO besleyici, SDI alıcı', 'tPU / tRDP / ilerleme / stall'),
           720, 170, 280, 300, S_OURS)
us = p.box(lab('u_spi : spi_exec', 'common/rtl/async', 'NUM_OF_CS 1, DATA_WIDTH 8', 'SDO_DEFAULT 0, Mode 0',
               'sdi_data_ready = sync_ready = 1'), 1080, 170, 300, 300, S_CORE)
pc = p.box(lab('p_core_resetn', 'flop: rst_n async clear', 'D = not core_rst'), 720, 560, 280, 80, S_RST)
mr = p.box(lab('MR25H256A', '(dış)'), 1520, 170, 200, 300, S_EXT_HI)
wn = p.box('spi_wp_n = spi_hold_n = \'1\'<br>(sabit, flop yok)', 1080, 560, 300, 60, S_NOTE)
p.path(sysb, ut, [(210, 190), (320, 190)], 'start, stop, mode,\npattern_sel, seed,\nstart_addr, len', lpos=-0.1)
p.path(ut, sysb, [(320, 310), (210, 310)], 'c_pass, c_fail,\ntest_result, phase,\ntest_err, first_fail_*')
p.path(sysb, ut, [(210, 410), (320, 410)], 'bypass, ext_*')
p.path(ut, ud, [(620, 220), (720, 220)], 'start, op, addr,\nlen, wr_data/valid')
p.path(ud, ut, [(720, 380), (620, 380)], 'rd_data/valid/last,\nsr_rdata, ready,\nbusy, done, err*')
p.path(ud, us, [(1000, 230), (1080, 230)], 'cmd, sdo')
p.path(us, ud, [(1080, 380), (1000, 380)], 'sdi, sync')
p.path(us, mr, [(1380, 260), (1520, 260)], 'CS, SCK, SI')
p.path(mr, us, [(1520, 390), (1380, 390)], 'SO')
p.path(ud, pc, [(860, 470), (860, 560)], 'core_rst')
p.path(pc, us, [(1000, 600), (1040, 600), (1040, 500), (1200, 500), (1200, 470)], 'core_resetn', S_EDGE_RST, lpos=0.3)
p.path(sysb, pc, [(210, 680), (760, 680), (760, 640)], 'rst_n (driver ve test IP\'ye de doğrudan)', S_EDGE_RST, lpos=-0.2)
p.path(wn, mr, [(1380, 590), (1620, 590), (1620, 470)], 'WP, HOLD')
p.box('<b>Generic\'ler</b><br>test: CNT_W 32, USE_CFG_PORTS false, DEF_START_ADDR 0, DEF_LEN 32768, BURST 256, '
      'CLEAR_VALUE 0x00, STATUS_FIX false, HAS_BYPASS true<br>driver/core: CLKS_PER_US 100, CLK_DIV 2, CS_T 1, '
      'DATA_WIDTH 8, SDI_DELAY 0, TPU_US 400, DO_WAKE true, TRDP_US 400, PROG_TO_CLKS 1000, '
      'WR_STALL_CLKS 100000, CORE_RST_CLKS 4', 280, 780, 1160, 80, S_NOTE)
legend(p, 1480, 620)

# ============================================================================
# SAYFA 3: mr25h256_drv iç bloklar
# ============================================================================
p = Page('3 - mr25h256_drv', 1760, 1040)
pages.append(p)
p.text('mr25h256_drv: iç bloklar', 30, 16, 900, 30, S_TITLE)
p.text('Bir paket = bir CS çevrimi = bir SPI komutu (kendi SYNC id\'si). Control FSM paketi seçer (pk_go + tip), '
       'packer komutları sırayla verir, SDO besleyici ve SDI alıcı veri akışını yürütür.', 30, 48, 1650, 22)
sysb = p.box(lab('Sistem tarafı', '(test IP / ext)'), 30, 110, 170, 700, S_EXT)
core = p.box(lab('spi_exec', '(u_spi)'), 1520, 110, 200, 700, S_CORE)
ctrl = p.box(lab('Control FSM (p_ctrl)', 'S_IDLE, S_TPU, S_WAKE, S_TRDP', 'S_IWREN, S_IRDSR1, S_IWRDI, S_IRDSR2',
                 'S_OWREN, S_OMAIN, S_OWRDI', 'S_ERR_RST, S_DONE', 'op/addr/len/sr_wdata latch, ready, err'),
             260, 120, 300, 180, S_OURS)
st = p.box(lab('Yapısal hata (p_struct)', 'SYNC_ID 9, UNEXP 9A, MISS B, PROG 8, STALL 5'), 260, 330, 300, 60, S_OURS)
rg = p.box(lab('p_range', 'len = 0 veya', 'addr+len > 32768'), 260, 570, 140, 70, S_OURS)
tpu = p.box(lab('p_tpu', 'rst_n\'den', 'TPU_US'), 420, 570, 140, 70, S_OURS)
rdp = p.box(lab('p_rdp: tRDP sayacı', 'WAKE bitti / WAKE\'te hata / rst_n'), 260, 660, 300, 60, S_OURS)
pk = p.box(lab('Packer (p_pack, p_cmd)', 'PK_IDLE -> PK_CMD -> PK_WAIT', 'pk_idx: CONFIG x3, CS aktif, başlık,',
               'veri TRANSFER(ler) <= 256, CS pasif, SYNC', 'sync_id, rem_w'), 700, 120, 320, 180, S_OURS)
sdo = p.box(lab('SDO besleyici (p_sdo)', 'başlık kuyruğu hq0..2 (opcode, AH, AL | status)', 'wbuf (1 byte), wr_left'),
            700, 360, 320, 110, S_OURS)
sdi = p.box(lab('SDI alıcı', 'exp_cnt; READ -> rd_*; RDSR -> sr_cap'), 700, 510, 320, 90, S_OURS)
cnt = p.box(lab('Sayaçlar', 'prog_cnt (PROG_TO_CLKS, wr beklerken sıfır)', 'stall_cnt (WR_STALL_CLKS)'), 700, 660, 320, 90, S_OURS)
p.path(sysb, ctrl, [(200, 180), (260, 180)], 'start, op,\naddr, len, sr_wdata')
p.path(ctrl, sysb, [(260, 280), (200, 280)], 'ready, busy, done,\nerr*, sr_rdata')
p.path(sysb, sdo, [(200, 420), (700, 420)], 'wr_data / wr_valid')
p.path(sdo, sysb, [(700, 455), (200, 455)], 'wr_ready')
p.path(sdi, sysb, [(700, 540), (200, 540)], 'rd_data / rd_valid / rd_last')
p.path(ctrl, pk, [(560, 170), (700, 170)], 'pk_go, pk_kind,\npk_opc')
p.path(pk, ctrl, [(700, 270), (560, 270)], 'pk_ok (doğru SYNC,\nsdi tam)')
p.path(st, ctrl, [(410, 330), (410, 300)], 'struct_err')
p.path(pk, core, [(1020, 160), (1520, 160)], 'cmd / cmd_valid')
p.path(core, pk, [(1520, 260), (1020, 260)], 'cmd_ready, sync / sync_valid')
p.path(sdo, core, [(1020, 400), (1520, 400)], 'sdo_data / sdo_valid')
p.path(core, sdo, [(1520, 440), (1020, 440)], 'sdo_ready')
p.path(core, sdi, [(1520, 555), (1020, 555)], 'sdi_data / sdi_valid')
p.path(pk, sdo, [(860, 300), (860, 360)], 'launch')
p.path(cnt, st, [(700, 705), (640, 705), (640, 360), (560, 360)], 'prog / stall', lpos=0.3)
p.path(rg, ctrl, [(260, 605), (235, 605), (235, 250), (260, 250)], 'range_bad', lpos=0.6)
p.path(tpu, ctrl, [(560, 600), (600, 600), (600, 230), (560, 230)], 'tpu_done', lpos=0.55)
p.path(rdp, ctrl, [(560, 690), (620, 690), (620, 200), (560, 200)], 'rdp_done', lpos=0.65)
p.path(ctrl, core, [(410, 120), (410, 90), (1620, 90), (1620, 110)], 'core_rst (top\'taki p_core_resetn üzerinden)', S_EDGE_RST, lpos=0.0)
p.box('<b>Opcode\'lar</b> (s.6 Tbl 2): WREN 06, WRDI 04, RDSR 05, WRSR 01, READ 03, WRITE 02, WAKE AB. '
      'SLEEP (B9) kullanılmaz. Adres AH = 0 &amp; addr[14:8] (A15 = 0), AL = addr[7:0].', 1060, 650, 420, 100, S_NOTE)
legend(p, 30, 840)

# ============================================================================
# SAYFA 4: driver FSM
# ============================================================================
p = Page('4 - Driver FSM', 1760, 1000)
pages.append(p)
p.text('mr25h256_drv: Control FSM (p_ctrl)', 30, 16, 900, 30, S_TITLE)
p.text('Yapısal hata (5 WR_UNDERRUN, 8 PROGRESS_TIMEOUT, 9 SYNC_ID, A UNEXPECTED_SDI, B MISSING_SDI) her işlem '
       'durumundan önceliklidir: S_ERR_RST (core_rst CORE_RST_CLKS), ready = 0. Her paket durumu: giriş = pk_go, çıkış = pk_ok.',
       30, 48, 1650, 22)
W, H = 170, 56
idle = p.box('S_IDLE', 60, 160, W, H, S_STATE)
tpu = p.box('S_TPU', 300, 160, W, H, S_STATE)
wake = p.box('S_WAKE<br>(AB)', 540, 160, W, H, S_STATE)
trdp = p.box('S_TRDP', 780, 160, W, H, S_STATE)
iwren = p.box('S_IWREN<br>(06)', 1020, 160, W, H, S_STATE)
ird1 = p.box('S_IRDSR1<br>(05)', 1260, 160, W, H, S_STATE)
iwrdi = p.box('S_IWRDI<br>(04)', 1260, 320, W, H, S_STATE)
ird2 = p.box('S_IRDSR2<br>(05)', 1020, 320, W, H, S_STATE)
owren = p.box('S_OWREN<br>(06)', 780, 480, W, H, S_STATE)
omain = p.box('S_OMAIN<br>(03 / 02 / 05 / 01)', 1020, 480, W, H, S_STATE)
owrdi = p.box('S_OWRDI<br>(04)', 1260, 480, W, H, S_STATE)
done = p.box('S_DONE<br>done 1 clk', 540, 640, W, H, S_STATE)
errs = p.box('S_ERR_RST', 300, 800, W, H, S_STATE)
p.path(idle, tpu, [(230, 188), (300, 188)], 'ready = 0')
p.path(idle, done, [(145, 216), (145, 560), (625, 560), (625, 640)], 'READ/WRITE aralık hatası: kod 1', lpos=0.0)
p.path(idle, omain, [(200, 216), (200, 600), (1105, 600), (1105, 536)], 'ready: READ / RDSR', lpos=0.3)
p.path(idle, owren, [(215, 216), (215, 508), (780, 508)], 'ready: WRITE / WRSR', lpos=0.4)
p.path(tpu, wake, [(470, 188), (540, 188)], 'tPU+tRDP\ndolu')
p.path(tpu, iwren, [(385, 160), (385, 110), (1105, 110), (1105, 160)], 'DO_WAKE = false', lpos=0.0)
p.path(wake, trdp, [(710, 188), (780, 188)], 'pk_ok')
p.path(trdp, iwren, [(950, 188), (1020, 188)], 'rdp_done')
p.path(iwren, ird1, [(1190, 188), (1260, 188)], 'pk_ok')
p.path(ird1, iwrdi, [(1345, 216), (1345, 320)], 'pk_ok\n(rd1 sakla)')
p.path(iwrdi, ird2, [(1260, 348), (1190, 348)], 'pk_ok')
p.path(ird2, omain, [(1105, 376), (1105, 480)], 'varlık OK,\nREAD/RDSR', lpos=-0.2)
p.path(ird2, owren, [(1050, 376), (1050, 440), (865, 440), (865, 480)], 'varlık OK, WRITE/WRSR', lpos=0.0)
p.path(ird2, done, [(1020, 348), (680, 348), (680, 640)], 'NO_DEVICE (kod 2), ready = 0', lpos=-0.4)
p.path(owren, omain, [(950, 508), (1020, 508)], 'pk_ok')
p.path(omain, owrdi, [(1190, 508), (1260, 508)], 'WRITE/WRSR')
p.path(omain, done, [(1060, 536), (1060, 668), (710, 668)], 'READ / RDSR', lpos=0.3)
p.path(owrdi, done, [(1345, 536), (1345, 684), (710, 684)], 'pk_ok', lpos=0.3)
p.path(done, idle, [(600, 696), (600, 760), (100, 760), (100, 216)], 'busy = 0', lpos=0.0)
p.path(errs, done, [(470, 828), (660, 828), (660, 696)], 'CORE_RST_CLKS', lpos=-0.3)
p.box('<b>Varlık testi</b> (S_IRDSR2): RDSR1.WEL = 1, RDSR2.WEL = 0 ve RDSR1 xor RDSR2 = 0x02 (Ö-6) değilse '
      'NO_DEVICE. Dört paket her zaman gider (WREN gittiyse WRDI de gider).', 60, 870, 700, 70, S_NOTE)
p.box('<b>Packer</b>: PK_IDLE --pk_go--&gt; PK_CMD (2002, 2100, 2208, 11FE, başlık 0100/0101/0102, veri 01xx/02xx '
      'parçaları, 11FF, 30id) --SYNC komutu--&gt; PK_WAIT --doğru id + sdi tam--&gt; pk_ok. Yapısal hatada bırakılır.',
      800, 870, 900, 70, S_NOTE)
p.box('<b>S_ERR_RST</b>: her paket durumundan (struct_err). Core reset CS\'yi hemen kaldırır. Abort yolunda '
      'tCSH garanti değildir (yalnız core arızasında).', 800, 760, 600, 70, S_NOTE)
legend(p, 1480, 300)

# ============================================================================
# SAYFA 5: mr25h256_test_pattern iç bloklar
# ============================================================================
p = Page('5 - mr25h256_test_pattern', 1760, 1000)
pages.append(p)
p.text('mr25h256_test_pattern: iç bloklar', 30, 16, 900, 30, S_TITLE)
p.text('Her geçiş bölgenin tamamını yazar veya okur (byte byte yaz-oku değil: adres hatasını gizler), BURST byte\'lık '
       'driver işlemlerine bölünür. Generator burst sınırlarında kesilmez, her geçişte bölge başı / seed\'e döner.',
       30, 48, 1650, 22)
sysb = p.box(lab('Sistem tarafı'), 30, 110, 170, 680, S_EXT)
drvb = p.box(lab('mr25h256_drv', '(mem_* portları)'), 1520, 110, 200, 680, S_EXT)
fsm = p.box(lab('Test FSM (p_test)', 'T_IDLE, T_P0, T_FIX_W, T_FIX_R', 'T_NEXT, T_WR, T_RD, T_END',
                'stop_req, test_err, drv_err_code', 'phase, test_result, done'), 260, 120, 320, 200, S_HI)
cfg = p.box(lab('p_cfg', 'mode 11, pattern >= 5,', 'len 0, bölge > 32768'), 260, 360, 150, 80, S_OURS)
stp = p.box(lab('Geçiş listesi', 'step_pat / step_act', '(mode, pattern, adım)'), 430, 360, 150, 80, S_OURS)
bst = p.box(lab('Burst bölücü', 'cur_addr, rg_left', 'blen = min(BURST, kalan)'), 700, 120, 300, 110, S_OURS)
gen = p.box(lab('Generator (p_gen)', 'gen_addr, lfsr; lf_next = step8(lfsr)', '0x55 / 0xAA / ADDR / LFSR / CLR',
                'yazmada wr handshake, okumada rd_valid ile ilerler'), 700, 290, 300, 150, S_OURS)
cmp = p.box(lab('Karşılaştırıcı', 'rd_data = gen_data ?', 'c_pass / c_fail (CNT_W, doyumlu)',
                'first_fail_addr / exp / act (ilk)'), 700, 500, 300, 150, S_OURS)
mux = p.box(lab('Bypass mux', 'mux_ext = HAS_BYPASS and', 'bypass_sel and T_IDLE', '',
                'bypass_sel yalnız T_IDLE', 've driver boşta güncellenir', '', 'test sırasında ext_* = 0'),
            1150, 120, 260, 620, S_OURS)
p.path(sysb, fsm, [(200, 180), (260, 180)], 'start, stop, mode,\npattern_sel, seed,\nstart_addr, len', lpos=-0.1)
p.path(fsm, sysb, [(260, 290), (200, 290)], 'busy, done, phase,\ntest_result, test_err')
p.path(cmp, sysb, [(700, 600), (200, 600)], 'c_pass, c_fail, first_fail_*')
p.path(sysb, mux, [(200, 710), (1150, 710)], 'bypass, ext_* (iki yönlü)')
p.path(fsm, bst, [(580, 160), (700, 160)], 'geçiş başı,\nsonraki burst')
p.path(bst, mux, [(1000, 160), (1150, 160)], 'start, op, addr, len')
p.path(gen, mux, [(1000, 330), (1150, 330)], 'wr_data, wr_valid')
p.path(mux, gen, [(1150, 410), (1000, 410)], 'wr_ready')
p.path(mux, cmp, [(1150, 560), (1000, 560)], 'rd_data, rd_valid')
p.path(gen, cmp, [(850, 440), (850, 500)], 'gen_data\n(beklenen)')
p.path(mux, fsm, [(1150, 250), (640, 250), (640, 300), (580, 300)], 'done, err, err_code, sr_rdata', lpos=-0.3)
p.path(cfg, fsm, [(335, 360), (335, 320)], 'cfg_bad')
p.path(stp, fsm, [(505, 360), (505, 320)], 'pattern, eylem')
p.path(mux, drvb, [(1410, 300), (1520, 300)], 'mem_* (komut)')
p.path(drvb, mux, [(1520, 500), (1410, 500)], 'mem_* (sonuç)')
p.box('<b>Pattern\'ler</b> (ANALIZ.md C, Ö-10)<br>0x55 / 0xAA: komşu bit kısa devresi<br>'
      'ADDR = addr[7:0] xor (0 &amp; addr[14:8]): adres hatası, sarma, aliasing<br>'
      'LFSR: x^16+x^14+x^13+x^11+1, bit = s0^s2^s3^s5, s &lt;- bit &amp; s[15:1]; byte başına 8 adım, '
      'i. byte = s(i+1)[7:0], seed 0 -&gt; 0xACE1 (ilk byte\'lar AC 22 47 37 C4 9D)<br>CLR = CLEAR_VALUE (0x00)',
      260, 760, 700, 150, S_NOTE)
legend(p, 1000, 760)

# ============================================================================
# SAYFA 6: test FSM
# ============================================================================
p = Page('6 - Test FSM', 1760, 980)
pages.append(p)
p.text('mr25h256_test_pattern: Test FSM (p_test)', 30, 16, 900, 30, S_TITLE)
p.text('Her driver işlemi done\'ında: drv err -&gt; T_END (test_err 3, drv_err_code), stop -&gt; T_END (test_err 4). '
       'Okuma uyuşmazlığı hata değildir: c_fail artar, test sürer.', 30, 48, 1650, 22)
W, H = 170, 56
tid = p.box('T_IDLE', 60, 160, W, H, S_STATE)
tp0 = p.box('T_P0<br>(RDSR)', 320, 160, W, H, S_STATE)
tfw = p.box('T_FIX_W<br>(WRSR 00)', 320, 340, W, H, S_STATE)
tfr = p.box('T_FIX_R<br>(RDSR)', 580, 340, W, H, S_STATE)
tnx = p.box('T_NEXT', 580, 160, W, H, S_STATE)
twr = p.box('T_WR<br>(WRITE burst)', 860, 100, W, H, S_STATE)
trd = p.box('T_RD<br>(READ burst)', 860, 240, W, H, S_STATE)
ten = p.box('T_END<br>done, test_result', 580, 560, W, H, S_STATE)
p.path(tid, tp0, [(230, 188), (320, 188)], 'start (geçerli)')
p.path(tid, ten, [(145, 216), (145, 588), (580, 588)], 'geçersiz: test_err 5 (SPI yok)', lpos=0.2)
p.path(tp0, tnx, [(490, 188), (580, 188)], 'status 00')
p.path(tp0, tfw, [(405, 216), (405, 340)], 'status != 00,\nSTATUS_FIX', lpos=-0.2)
p.path(tp0, ten, [(320, 200), (290, 200), (290, 604), (580, 604)], 'status != 00, !FIX: err 1', lpos=0.3)
p.path(tfw, tfr, [(490, 368), (580, 368)], 'done')
p.path(tfr, tnx, [(665, 340), (665, 216)], '00')
p.path(tfr, ten, [(665, 396), (665, 560)], '!= 00: err 2')
p.path(tnx, twr, [(750, 175), (800, 175), (800, 128), (860, 128)], 'yazma geçişi', lpos=0.3)
p.path(tnx, trd, [(750, 200), (810, 200), (810, 268), (860, 268)], 'okuma geçişi', lpos=0.3)
p.path(twr, tnx, [(945, 100), (945, 70), (625, 70), (625, 160)], 'geçiş bitti (step + 1)', lpos=0.0)
p.path(trd, tnx, [(945, 296), (945, 320), (710, 320), (710, 216)], 'geçiş bitti', lpos=0.0)
p.path(tnx, ten, [(750, 210), (780, 210), (780, 576), (750, 576)], 'liste bitti / stop', lpos=0.2)
p.path(twr, ten, [(1030, 128), (1080, 128), (1080, 596), (750, 596)], 'drv err (3) / stop (4)', lpos=0.3)
p.path(trd, ten, [(1030, 268), (1060, 268), (1060, 608), (750, 608)], '', lpos=0.3)
p.path(ten, tid, [(580, 572), (100, 572), (100, 216)], 'phase 6 / 7', lpos=0.3)
p.box('<b>Geçiş listesi</b> (Y yaz, O oku; p\' = ALL ise ADDR)<br>'
      'FULL ALL: 55Y 55O AAY AAO ADDRY ADDRO LFSRY LFSRO CLRY CLRO<br>FULL tek p: pY pO CLRY CLRO<br>'
      'WRITE_ONLY: p\'Y<br>CHECK_CLEAR: p\'O CLRY CLRO<br>T_WR / T_RD: done\'da kalan varsa sonraki burst (aynı durum).',
      1150, 100, 560, 160, S_NOTE)
p.box('<b>phase</b>: 0 IDLE, 1 P0, 2 PATTERN_WRITE, 3 PATTERN_CHECK, 4 CLEAR_WRITE, 5 CLEAR_CHECK, '
      '6 DONE_OK, 7 FAIL/ERR/STOPPED (sonraki start\'a kadar tutulur).<br><b>test_result</b> = 1 ancak done, '
      'c_fail = 0, test_err = 0.<br><b>start</b>: busy iken ve driver busy (ext işlemi) iken yok sayılır; '
      'sayaçlar, test_result, test_err, first_fail_* temizlenir.', 1150, 290, 560, 160, S_NOTE)
legend(p, 1150, 500)

# ============================================================================
# SAYFA 7: paket zamanlaması
# ============================================================================
p = Page('7 - Paket zamanlamasi', 1760, 1100)
pages.append(p)
p.text('Paket zamanlaması (100 MHz, CLK_DIV = 2, CS_T = 1; simülasyonda ölçüldü)', 30, 16, 1500, 30, S_TITLE)
p.text('A) READ başlangıcı, bit seviyesinde (1 px ≈ 1,8 ns). B) İşlem dizileri (ölçeksiz). '
       'Kaynak: docs/analiz/olcum_sonuc.txt, sim/log. Datasheet s.10 Şekil 8, s.17-19 Tbl 13 / Şekil 15.',
       30, 48, 1650, 22)
X0 = 200
def tx(t):
    return X0 + round(t * 0.55)
Y_CS, Y_SCK, Y_SI, Y_SO = 150, 240, 330, 420
for yy, nm in ((Y_CS, 'CS'), (Y_SCK, 'SCK'), (Y_SI, 'SI (MOSI)'), (Y_SO, 'SO (MISO)')):
    p.text('<b>' + nm + '</b>', 30, yy - 12, 120, 30)
HI = -36
TE = 1720
p.line([(tx(-150), Y_CS + HI), (tx(0), Y_CS + HI), (tx(0), Y_CS), (tx(TE), Y_CS)])
rises = [120 + 60 * k for k in range(24)] + [1580 + 60 * k for k in range(2)]
pts = [(tx(-150), Y_SCK)]
for r in rises:
    pts += [(tx(r), Y_SCK), (tx(r), Y_SCK + HI), (tx(r + 30), Y_SCK + HI), (tx(r + 30), Y_SCK)]
pts.append((tx(TE), Y_SCK))
p.line(pts, S_WAVE.replace('strokeWidth=2', 'strokeWidth=1'))
for k, b in enumerate('00000011'):
    p.box(b, tx(rises[k] - 30), Y_SI - 28, tx(rises[k] + 30) - tx(rises[k] - 30), 24, S_BUS)
p.box('AH = 0, A14..A8', tx(rises[8] - 30), Y_SI - 28, tx(rises[15] + 30) - tx(rises[8] - 30), 24, S_BUS)
p.box('AL = A7..A0', tx(rises[16] - 30), Y_SI - 28, tx(rises[23] + 30) - tx(rises[16] - 30), 24, S_BUS)
p.text('opcode 03h', tx(120), Y_SI + 2, 120, 20)
p.text('SI = 0 (SDO idle)', tx(1560), Y_SI + 2, 160, 20)
p.text('high-Z', tx(0), Y_SO - 24, 80, 20)
p.box('D7 (byte 0) ...', tx(1530), Y_SO - 28, tx(1720) - tx(1530), 24, S_BUSO)
dy = 480
p.line([(tx(0), dy), (tx(120), dy)], S_DIM, 'tCSS 120 ns (>= 10)')
p.line([(tx(120), dy + 40), (tx(180), dy + 40)], S_DIM, '1 bit 60 ns\ntWH = tWL 30 (>= 11)')
p.line([(tx(1500), dy), (tx(1580), dy)], S_DIM, 'başlık -> veri\nTRANSFER +20 ns')
p.line([(tx(120), dy + 90), (tx(1530), dy + 90)], S_DIM, '24 SCK: opcode + 16 bit adres (TRANSFER 0102)')
p.box('<b>MISO örnekleme</b>: SO, SCK düşen kenarından tV (&lt;= 10 ns, Grade 1) sonra değişir. Core SCK ↓ + 40 ns '
      '(+10 ns x SDI_DELAY) anında örnekler: SDI_DELAY = 0\'da tV + kart için 30 ns bütçe. Tarama: 39 ns doğru, '
      '40 ns hatalı. Testler tV 5 / 25 ns, NEG 45 ns.', 1150, 110, 570, 120, S_NOTE)
p.box('<b>Paket sonu</b>: son SCK ↑ -&gt; CS ↑ 100 ns, son SCK ↓ -&gt; CS ↑ 70 ns (tCSH &gt;= 10); '
      'CS high &gt;= 190 ns (tCS &gt;= 40); CS byte sınırında kalkar (s.6).', 1150, 250, 570, 80, S_NOTE)
# B) işlem dizileri
YB = 680
p.text('<b>B) İşlem dizileri</b> (her kutu bir paket = bir CS çevrimi; süre launch -&gt; SYNC)', 30, YB - 50, 1200, 24)
def seq(y, name, items, total):
    p.text('<b>' + name + '</b>', 30, y + 8, 160, 40)
    x = 200
    for (t, w, sty) in items:
        p.box(t, x, y, w, 50, sty)
        x += w + 8
    p.text(total, x + 10, y + 14, 380, 30)
S_WAIT = S_EXT.replace('verticalAlign=top;', 'verticalAlign=middle;')
S_PK = S_OURS.replace('verticalAlign=top;', 'verticalAlign=middle;')
seq(YB, 'READ N', [('READ: 03 AH AL + N byte<br>2,29 + 0,48(N-1) + 0,02(⌈N/256⌉-1) us', 420, S_PK)],
    '256: 124,72 us; 32768: 15 733 us')
seq(YB + 80, 'WRITE N', [('WREN 06<br>0,83 us', 120, S_PK), ('WRITE: 02 AH AL + N byte<br>(READ ile aynı süre)', 320, S_PK),
                         ('WRDI 04<br>0,83 us', 120, S_PK)], '256: 126,5 us; 32768: 15 734,7 us')
seq(YB + 160, 'RDSR / WRSR', [('RDSR 05 + 1<br>1,33 us', 140, S_PK), ('|', 20, S_WAIT), ('WREN', 90, S_PK),
                              ('WRSR 01 v<br>1,31 us', 130, S_PK), ('WRDI', 90, S_PK)], 'RDSR 1,35 us; WRSR 3,02 us (start -> done)')
seq(YB + 240, 'INIT', [('tPU<br>400 us (rst_n\'den)', 150, S_WAIT), ('WAKE AB<br>0,83', 100, S_PK),
                       ('tRDP 400 us<br>(CS high)', 150, S_WAIT), ('WREN', 80, S_PK), ('RDSR1<br>WEL=1', 90, S_PK),
                       ('WRDI', 80, S_PK), ('RDSR2<br>WEL=0', 90, S_PK)], 'reset sonrası ilk: ~806 us; hata sonrası ~405 us')
p.box('<b>Komut dizisi</b> (her paket): 2002 2100 2208 11FE | başlık 0100 (opcode) / 0101 (WRSR) / 0102 (opcode + adres) | '
      'veri 02xx (oku) / 01xx (yaz), &lt;= 256 kelimelik parçalar | 11FF 30id.<br>'
      '<b>32 KB FULL / ALL test</b>: 5 x (128 x WRITE 256 + 128 x READ 256) + P0 + INIT = 161,536 ms (T30).',
      200, YB + 320, 1300, 70, S_NOTE)


# ---------------------------------------------------------------- çıktı
def write():
    x = ('<?xml version="1.0" encoding="UTF-8"?>\n'
         '<mxfile host="app.diagrams.net" agent="gen_drawio.py" type="device">'
         + ''.join(pg.xml(i + 1) for i, pg in enumerate(pages)) + '</mxfile>\n')
    with open(OUT, 'w', encoding='utf-8') as f:
        f.write(x)
    print('yazıldı:', OUT, f'({len(pages)} sayfa)')


# ---------------------------------------------------------------- önizleme
def _label_lines(v):
    v = re.sub(r'<br\s*/?>', '\n', v)
    return [html.unescape(t) for t in re.sub(r'<[^>]+>', '', v).split('\n')]


def preview(d):
    """Kaba SVG önizlemesi: kutular, kenar yolları ve etiketler (draw.io ile aynı noktalar)."""
    os.makedirs(d, exist_ok=True)
    for i, pg in enumerate(pages):
        o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{pg.w}" height="{pg.h}" '
             f'font-family="Helvetica, Arial" font-size="10"><rect width="100%" height="100%" fill="white"/>']
        for (x, y, w, h, sty, label) in pg.boxes.values():
            fill = re.search(r'fillColor=(#\w+|none)', sty)
            fill = fill.group(1) if fill else 'none'
            if sty.startswith('rhombus'):
                o.append(f'<polygon points="{x + w / 2},{y} {x + w},{y + h / 2} {x + w / 2},{y + h} {x},{y + h / 2}" '
                         f'fill="{fill}" stroke="#666"/>')
            elif not sty.startswith('text;'):
                dash = ' stroke-dasharray="5,3"' if 'dashed=1' in sty else ''
                sw = ' stroke-width="3"' if 'strokeWidth=3' in sty else ''
                o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="#666"{dash}{sw}/>')
            lines = _label_lines(label)
            ty = y + (h / 2 - 6 * len(lines) + 10 if 'verticalAlign=middle' in sty else 14)
            for t in lines:
                o.append(f'<text x="{x + 5}" y="{ty}">{html.escape(t)}</text>')
                ty += 12
        for (pts, label, sty, lpos) in pg.paths:
            col = '#b85450' if 'b85450' in sty else '#222'
            o.append('<polyline fill="none" stroke="%s" %s points="%s"/>' % (
                col, 'stroke-dasharray="5,3"' if 'dashed=1' in sty else '',
                ' '.join(f'{a},{b}' for a, b in pts)))
            if 'endArrow=none' not in sty:
                bx, by = pts[-1]
                o.append(f'<circle cx="{bx}" cy="{by}" r="3" fill="{col}"/>')
            if label:
                seg = [abs(a[0] - b[0]) + abs(a[1] - b[1]) for a, b in zip(pts, pts[1:])]
                half, k = sum(seg) * (lpos + 1) / 2, 0
                while k < len(seg) - 1 and half > seg[k]:
                    half -= seg[k]
                    k += 1
                a, b = pts[k], pts[k + 1]
                f = half / seg[k] if seg[k] else 0
                lx, ly = a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f
                lines = label.split('\n')
                wmax = max(len(t) for t in lines) * 5.4
                hh = 12 * len(lines)
                o.append(f'<rect x="{lx - wmax / 2}" y="{ly - hh / 2}" width="{wmax}" height="{hh}" '
                         f'fill="white" opacity="0.85"/>')
                for j, t in enumerate(lines):
                    o.append(f'<text x="{lx}" y="{ly - hh / 2 + 10 + 12 * j}" text-anchor="middle" '
                             f'fill="#0b4f9c">{html.escape(t)}</text>')
        o.append('</svg>')
        with open(os.path.join(d, f'page{i + 1}.svg'), 'w', encoding='utf-8') as f:
            f.write('\n'.join(o))


if __name__ == '__main__':
    write()
    if '--preview' in sys.argv:
        preview(sys.argv[sys.argv.index('--preview') + 1])
