CREATE TABLE manual_destination_key(singleton boolean PRIMARY KEY CHECK(singleton),secret bytea NOT NULL);
REVOKE ALL ON manual_destination_key FROM PUBLIC;
INSERT INTO manual_destination_key VALUES(true,uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid()));
CREATE TEMP TABLE saldo_sebelum_manual ON COMMIT DROP AS SELECT nasabah_id,saldo_rp FROM v_saldo_nasabah;
ALTER TABLE penarikan_saldo ADD COLUMN sumber text NOT NULL DEFAULT 'xendit_test',
 ADD COLUMN metode text, ADD COLUMN saldo_awal numeric, ADD COLUMN alasan text,
 ADD COLUMN petugas bigint REFERENCES akun(id), ALTER COLUMN business_id DROP NOT NULL,
 DROP CONSTRAINT penarikan_saldo_status_check,
 ADD CHECK ((sumber='xendit_test' AND business_id IS NOT NULL AND status IN ('pending','unknown','pending_compliance','processing','succeeded','failed','reversed'))
 OR (sumber='manual' AND business_id IS NULL AND metode IS NOT NULL AND metode IN ('bank','wallet','tunai') AND saldo_awal>=nominal AND status IN ('pending','approved','processing','ready_for_pickup','completed','rejected')));
CREATE TABLE penarikan_audit(ref uuid REFERENCES penarikan_saldo, status text NOT NULL, aktor bigint NOT NULL REFERENCES akun, catatan text, waktu timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(ref,status));
CREATE INDEX penarikan_manual_queue ON penarikan_saldo(status,dibuat DESC) WHERE sumber='manual';
CREATE FUNCTION stop_dispatch() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF (TG_OP='INSERT' AND NEW.sumber='xendit_test') OR (TG_OP='UPDATE' AND NEW.percobaan<>OLD.percobaan) THEN
 RAISE EXCEPTION 'Pengiriman payout otomatis dinonaktifkan'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER stop_dispatch BEFORE INSERT OR UPDATE ON penarikan_saldo FOR EACH ROW EXECUTE FUNCTION stop_dispatch();
CREATE OR REPLACE VIEW v_saldo_nasabah AS
SELECT n.id AS nasabah_id,n.kode_akun AS kode_nasabah,n.nama,
 b.buku-h.cadangan AS saldo_rp,w.total_kg,w.kg_tahun_ini,b.buku AS saldo_buku_rp,h.cadangan AS dicadangkan_rp
FROM akun n
CROSS JOIN LATERAL (SELECT coalesce(sum(nominal),0) AS buku FROM v_mutasi_saldo WHERE nasabah_id=n.id) b
CROSS JOIN LATERAL (SELECT coalesce(sum(nominal),0) AS cadangan FROM penarikan_saldo WHERE nasabah_id=n.id
 AND status IN ('pending','unknown','processing','pending_compliance','approved','ready_for_pickup')) h
CROSS JOIN LATERAL (SELECT coalesce(sum(berat_kg),0) AS total_kg,
 coalesce(sum(berat_kg) FILTER (WHERE extract(year FROM tanggal_setoran)=extract(year FROM now() AT TIME ZONE 'Asia/Jakarta')),0) AS kg_tahun_ini
 FROM v_riwayat_setoran WHERE nasabah_id=n.id) w WHERE n.peran='nasabah';
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM saldo_sebelum_manual a FULL JOIN v_saldo_nasabah b USING(nasabah_id)
 WHERE a.saldo_rp IS DISTINCT FROM b.saldo_rp) THEN RAISE EXCEPTION 'Saldo historis berubah'; END IF;
END $$;
