LOCK TABLE penarikan_saldo IN SHARE ROW EXCLUSIVE MODE;
INSERT INTO mutasi_penarikan(ref,jenis)
SELECT ref,'debit' FROM penarikan_saldo
WHERE sumber='manual' AND status IN ('approved','processing','ready_for_pickup')
ON CONFLICT (ref,jenis) DO NOTHING;

CREATE OR REPLACE VIEW v_saldo_nasabah AS
SELECT n.id AS nasabah_id,n.kode_akun AS kode_nasabah,n.nama,
 b.buku-h.cadangan AS saldo_rp,w.total_kg,w.kg_tahun_ini,b.buku AS saldo_buku_rp,h.cadangan AS dicadangkan_rp
FROM akun n
CROSS JOIN LATERAL (SELECT coalesce(sum(nominal),0) AS buku FROM v_mutasi_saldo WHERE nasabah_id=n.id) b
CROSS JOIN LATERAL (SELECT coalesce(sum(nominal),0) AS cadangan FROM penarikan_saldo WHERE nasabah_id=n.id
 AND ((sumber='manual' AND status='pending') OR (sumber='xendit_test' AND status IN ('pending','unknown','processing','pending_compliance')))) h
CROSS JOIN LATERAL (SELECT coalesce(sum(berat_kg),0) AS total_kg,
 coalesce(sum(berat_kg) FILTER (WHERE extract(year FROM tanggal_setoran)=extract(year FROM now() AT TIME ZONE 'Asia/Jakarta')),0) AS kg_tahun_ini
 FROM v_riwayat_setoran WHERE nasabah_id=n.id) w WHERE n.peran='nasabah';
