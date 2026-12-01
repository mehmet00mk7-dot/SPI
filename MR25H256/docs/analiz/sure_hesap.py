#!/usr/bin/env python3
# ANALIZ.md bölüm D/G süreleri. Paket süreleri olcum_sonuc.txt'den (CS_T=1, launch->SYNC, ns).
# Driver'ın paketler arası ek yükü (SYNC -> sonraki launch) RTL yokken bilinmiyor: OVH_NS tahmini.
import math
OP1, RDSR, WRSR = 830, 1330, 1310          # tek opcode (WREN/WRDI/WAKE), RDSR, WRSR
def rw(n):                                  # READ / WRITE paketi, n veri byte'ı (ölçümle birebir)
    return 2290 + 480*(n-1) + 20*(math.ceil(n/256)-1)
OVH_NS = 50                                 # tahmini: paket başına 5 clk driver/test IP ek yükü
for n, m in [(1,2290),(256,124690),(257,125190),(32768,15732990)]:
    assert rw(n) == m, (n, rw(n), m)
def op_read(n):  return rw(n) + OVH_NS
def op_write(n): return OP1 + rw(n) + OP1 + 3*OVH_NS
def op_wrsr():   return OP1 + WRSR + OP1 + 3*OVH_NS
def op_rdsr():   return RDSR + OVH_NS
def init(tpu=True, wake=True):
    t = (400_000 if tpu else 0) + ((OP1 + 400_000) if wake else 0)
    return t + 2*OP1 + 2*RDSR + (4 + wake)*OVH_NS
print("Islem sureleri (us, OVH dahil / haric):")
for n in [1,256,257,32768]:
    print(f"  READ {n:5d}: {op_read(n)/1e3:10.2f} / {rw(n)/1e3:10.2f}   WRITE {n:5d}: {op_write(n)/1e3:10.2f} / {(2*OP1+rw(n))/1e3:10.2f}")
print(f"  RDSR {op_rdsr()/1e3:.2f}/{RDSR/1e3:.2f}  WRSR {op_wrsr()/1e3:.2f}/{(2*OP1+WRSR)/1e3:.2f}")
print(f"  INIT ilk (tPU+WAKE): {init()/1e3:.2f}  yapisal hata sonrasi: {init(False)/1e3:.2f}  DO_WAKE=false: {init(False,False)/1e3:.2f}")
def region(length, burst, f):
    q, r = divmod(length, burst); return q*f(burst) + (f(r) if r else 0)
def full(length=32768, burst=256, npat=4, with_init=True):
    p = region(length, burst, op_write) + region(length, burst, op_read)
    return (init() if with_init else 0) + op_rdsr() + (npat+1)*p, p
for b in [256, 32768]:
    t, p = full(burst=b)
    print(f"FULL / ALL / 32768 B / BURST={b}: gecis(yaz+oku)={p/1e6:.3f} ms, toplam={t/1e6:.2f} ms (INIT dahil), INIT haric {(t-init())/1e6:.2f} ms")
    print(f"   karsilastirma sayisi c_pass = {5*32768}")
t,_ = full(npat=1); print(f"FULL / tek pattern / 32768: {t/1e6:.2f} ms")
print(f"WRITE_ONLY 32768: {(init()+op_rdsr()+region(32768,256,op_write))/1e6:.2f} ms")
print(f"CHECK_CLEAR 32768: {(init()+op_rdsr()+region(32768,256,op_read)+region(32768,256,op_write)+region(32768,256,op_read))/1e6:.2f} ms")
