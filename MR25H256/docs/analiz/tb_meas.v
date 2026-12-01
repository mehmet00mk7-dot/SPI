`timescale 1ns/100ps
// ============================================================================
// tb_meas.v - ANALİZ ÖLÇÜMÜ (RTL değil, test değil): common/rtl/async/spi_exec
// netlist'ini ANALIZ.md bölüm D'de önerilen MR25H256 paketleriyle sürer ve SPI
// zamanlamasını ölçer:
//   * paket launch (ilk komut kabulü) -> SYNC süresi, CS low süresi, SCK sayısı
//   * tCSS (CS ↓ -> ilk SCK ↑), tCSH (son SCK ↑ / ↓ -> CS ↑), tCS (CS high, ardışık paket)
//   * tWH / tWL (SCK high / low min), tSU / tH (SI'nin SCK ↑'ye göre setup / hold min)
//   * CS ↓ anında SCK seviyesi (Mode 0 algılama, s.6), CS ↑ byte sınırında mı (s.6)
//   * paket içi en uzun SCK durması (TRANSFER komutları arası boşluk)
// Slave basit bir MR25H256 benzeridir: komut/adres SCK ↑'de alınır, READ / RDSR
// verisi SCK ↓'den SO_DLY sonra SO'ya çıkar (s.5 Tbl 1, s.7 Fig 4, s.10 Fig 8,
// s.17 Tbl 13 tV). Dizi içeriği: mem[a] = a[7:0] ^ {1'b0,a[14:8]} ^ 8'h3C.
// SO_DLY taranarak MISO örnekleme penceresi bulunur (run_olcum.sh).
// Datasheet: Everspin MR25H256/MR25H256A Rev. 1.5 3/2018.
// ============================================================================
module tb_meas;
  parameter CS_T   = 1;
  parameter real SO_DLY = 10.0;  // SCK ↓ -> SO değişimi (tV + kart gidiş-dönüş)
  parameter MODE   = 0;          // 0: tam paket listesi, 1: yalnız READ 64 (pencere taraması)
  parameter DW = 8;
  reg clk=0, rstn=0; always #5 clk=~clk;
  reg [15:0] cmd; reg cmd_valid=0; wire cmd_ready;
  reg [DW-1:0] sdo_data; reg sdo_valid=0; wire sdo_ready;
  wire sdi_valid; wire [DW-1:0] sdi_data; wire sync_valid; wire [7:0] sync;
  wire sclk, mosi, sdo_t, tw; wire [0:0] cs; reg miso=1'bz;
  spi_exec u(.clk(clk),.resetn(rstn),.cmd_ready(cmd_ready),.cmd_valid(cmd_valid),.cmd(cmd),
    .sdo_data_valid(sdo_valid),.sdo_data_ready(sdo_ready),.sdo_data(sdo_data),
    .sdi_data_ready(1'b1),.sdi_data_valid(sdi_valid),.sdi_data(sdi_data),
    .sync_ready(1'b1),.sync_valid(sync_valid),.sync(sync),.echo_sclk(1'b0),
    .sclk(sclk),.sdo(mosi),.sdo_t(sdo_t),.sdi(miso),.cs(cs),.three_wire(tw));

  function [7:0] memv(input [14:0] a); memv = a[7:0] ^ {1'b0,a[14:8]} ^ 8'h3C; endfunction

  // ---- slave: SCK ↑'de opcode + 16 bit adres; READ/RDSR'de SO, SCK ↓ + SO_DLY
  reg [7:0] op; integer bitc; reg [15:0] adr; reg [7:0] sh; reg [7:0] SR = 8'h02; reg [7:0] wsh; integer nwerr = 0;
  always @(negedge cs[0]) begin bitc=0; op=0; adr=0; end
  always @(posedge cs[0]) miso <= #(SO_DLY) 1'bz;
  always @(posedge sclk) if(!cs[0]) begin
    if (bitc<8) op = {op[6:0],mosi}; else if (bitc<24) adr = {adr[14:0],mosi};
    else if (op==8'h02) begin wsh = {wsh[6:0],mosi};
      if ((bitc-24)%8==7 && wsh !== memv(adr[14:0] + (bitc-24)/8)) nwerr=nwerr+1; end
    bitc=bitc+1;
  end
  always @(negedge sclk) if(!cs[0]) begin
    if (op==8'h05 && bitc>=8) begin
      if (bitc==8) sh = SR; miso <= #(SO_DLY) sh[7-((bitc-8)%8)];
    end else if (op==8'h03 && bitc>=24) begin
      if ((bitc-24)%8==0) sh = memv(adr[14:0] + (bitc-24)/8);
      miso <= #(SO_DLY) sh[7-((bitc-24)%8)];
    end
  end

  // ---- ölçümler
  real t_csf, t_lastrise, t_lastfall, t_firstrise, t_prev_csr; integer nsck;
  real tmin_hi, tmin_lo, t_r, t_f; real tcs_min; real tsu_min, th_min, t_mosi;
  real tcss_min, tcsh_r_min, tcsh_f_min, gap_max, gap_pkt; integer n_badbyte, n_mode;
  initial begin tcs_min=1e9; tmin_hi=1e9; tmin_lo=1e9; tsu_min=1e9; th_min=1e9; t_prev_csr=-1;
    tcss_min=1e9; tcsh_r_min=1e9; tcsh_f_min=1e9; gap_max=0; n_badbyte=0; n_mode=0; t_r=-1; t_f=-1; end
  always @(negedge cs[0]) if (rstn) begin t_csf=$realtime; nsck=0; t_firstrise=-1; gap_pkt=0;
     if (sclk !== 1'b0) n_mode=n_mode+1;
     if (t_prev_csr>0 && t_csf-t_prev_csr<tcs_min) tcs_min=t_csf-t_prev_csr; end
  real t_cslow; integer nsck_pkt;
  always @(posedge cs[0]) if (rstn) begin t_prev_csr=$realtime; t_cslow=$realtime-t_csf; nsck_pkt=nsck;
     if (nsck%8!=0) n_badbyte=n_badbyte+1;
     if (t_firstrise-t_csf<tcss_min) tcss_min=t_firstrise-t_csf;
     if ($realtime-t_lastrise<tcsh_r_min) tcsh_r_min=$realtime-t_lastrise;
     if ($realtime-t_lastfall<tcsh_f_min) tcsh_f_min=$realtime-t_lastfall; end
  always @(posedge sclk) if(!cs[0]) begin nsck=nsck+1; if(t_firstrise<0) t_firstrise=$realtime;
     else if ($realtime-t_lastrise>gap_pkt) gap_pkt=$realtime-t_lastrise;
     t_lastrise=$realtime; t_r=$realtime; if(t_f>0 && t_r-t_f<tmin_lo) tmin_lo=t_r-t_f;
     if ($realtime - t_mosi < tsu_min) tsu_min=$realtime-t_mosi; end
  always @(negedge sclk) if(!cs[0]) begin t_lastfall=$realtime; t_f=$realtime;
     if(t_r>0 && t_f-t_r<tmin_hi) tmin_hi=t_f-t_r; end
  always @(mosi) begin t_mosi=$realtime; if (!cs[0] && t_r>0 && $realtime-t_r < th_min) th_min=$realtime-t_r; end

  // ---- komut sürücü (komutlar arka arkaya, her clock bir komut kabul edilebilir)
  task send(input [15:0] c); begin cmd<=c; cmd_valid<=1; @(posedge clk); while(!cmd_ready) @(posedge clk); cmd_valid<=0; end endtask
  // ---- SDO kaynağı: hdr_n byte başlık (opcode + adres) ardından dat_n byte veri; her zaman hazır
  reg [7:0] hq [0:3]; integer hn, dn, si; reg [14:0] wa;
  function [7:0] sdo_at(input integer i); sdo_at = (i<hn) ? hq[i] : memv(wa + (i-hn)); endfunction
  always @(posedge clk) if (sdo_valid && sdo_ready) begin si=si+1; if (si<hn+dn) sdo_data<=sdo_at(si); else sdo_valid<=0; end
  task load(input integer nh, input integer nd); begin si=0; hn=nh; dn=nd; sdo_data<=hq[0]; sdo_valid<=1; end endtask

  real t_l; integer nw, nerr; reg [14:0] ra;
  always @(posedge clk) if (sdi_valid) begin
    if (op==8'h03 && sdi_data !== memv(ra+nw)) nerr=nerr+1;
    if (op==8'h05 && sdi_data !== SR) nerr=nerr+1;
    nw=nw+1; end

  // kind: 0 tek opcode (WREN/WRDI/WAKE), 1 RDSR, 2 WRSR, 3 READ n, 4 WRITE n
  task pkt(input integer kind, input [7:0] opc, input integer n, input [7:0] id);
    integer rem, k; begin
    nw=0; nerr=0; ra=15'h0100; wa=15'h0100;
    hq[0]=opc; hq[1]=8'h01; hq[2]=8'h00;            // adres 0x0100 (A15 = 0)
    if (kind==0 || kind==1) load(1,0); else if (kind==2) begin hq[1]=8'h00; load(2,0); end
    else if (kind==3) load(3,0); else load(3,n);
    @(posedge clk);
    send(16'h2002); t_l=$realtime-10; send(16'h2100); send(16'h2208);
    send(16'h1000|(CS_T<<8)|16'h00FE);
    if (kind==0) send(16'h0100);
    else if (kind==1) begin send(16'h0100); send(16'h0200); end
    else if (kind==2) send(16'h0101);
    else begin
      send(16'h0102);
      rem=n; while (rem>0) begin k=(rem>256)?256:rem;
        send(((kind==3)?16'h0200:16'h0100) | (k-1)); rem=rem-k; end
    end
    send(16'h1000|(CS_T<<8)|16'h00FF); send(16'h3000|id);
    @(posedge clk); while(!sync_valid) @(posedge clk);
    if (gap_pkt>gap_max) gap_max=gap_pkt;
    $display("PKT kind=%0d op=%02h n=%0d | launch->SYNC %0.1f ns | CS low %0.1f ns | SCK %0d | sdi %0d | err %0d | maxgap %0.1f ns",
      kind, opc, n, $realtime-t_l, t_cslow, nsck_pkt, nw, nerr, gap_pkt);
  end endtask

  integer tot_err;
  initial begin
    tot_err=0;
    repeat(5) @(posedge clk); rstn<=1; repeat(5) @(posedge clk);
    $display("CS_T=%0d SO_DLY=%0.1f", CS_T, SO_DLY);
    if (MODE==0) begin
      pkt(0,8'hAB,0,1); pkt(0,8'h06,0,2); pkt(0,8'h04,0,3);
      pkt(1,8'h05,0,4); tot_err=tot_err+nerr;
      pkt(2,8'h01,0,5);
      pkt(3,8'h03,1,6);     tot_err=tot_err+nerr;
      pkt(3,8'h03,256,7);   tot_err=tot_err+nerr;
      pkt(3,8'h03,257,8);   tot_err=tot_err+nerr;
      pkt(3,8'h03,32768,9); tot_err=tot_err+nerr;
      pkt(4,8'h02,1,10); pkt(4,8'h02,256,11); pkt(4,8'h02,257,12); pkt(4,8'h02,32768,13);
      $display("SCK high min %0.1f low min %0.1f | tCS min %0.1f | tCSS min %0.1f | tCSH(son SCK↑) min %0.1f tCSH(son SCK↓) min %0.1f",
         tmin_hi, tmin_lo, tcs_min, tcss_min, tcsh_r_min, tcsh_f_min);
      $display("SI tSU min %0.1f tH min %0.1f | CS↓'de SCK!=0: %0d | byte sınırı dışı CS↑: %0d | paket içi en uzun SCK boşluğu %0.1f ns",
         tsu_min, th_min, n_mode, n_badbyte, gap_max);
    end else begin
      pkt(1,8'h05,0,1); tot_err=tot_err+nerr;
      pkt(3,8'h03,64,2); tot_err=tot_err+nerr;
    end
    tot_err = tot_err + nwerr;
    if (tot_err!=0) $display("RESULT FAIL (%0d hatalı byte)", tot_err); else $display("RESULT OK");
    $finish;
  end
endmodule
