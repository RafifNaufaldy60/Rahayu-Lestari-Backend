CREATE TEMP TABLE saldo_sebelum ON COMMIT DROP AS SELECT nasabah_id,saldo_rp FROM v_saldo_nasabah;
ALTER TABLE setoran ADD COLUMN metode_penerimaan text NOT NULL DEFAULT 'tabungan'
  CHECK (metode_penerimaan IN ('tunai','tabungan'));
ALTER TABLE jenis_sampah ADD COLUMN tampil boolean NOT NULL DEFAULT true,
  ADD COLUMN revisi integer NOT NULL DEFAULT 1,
  ADD COLUMN foto bytea, ADD COLUMN foto_tipe text CHECK(foto_tipe IN ('image/jpeg','image/png')),
  ADD COLUMN diubah timestamptz;
CREATE TABLE riwayat_perubahan_harga (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, jenis_sampah_id integer NOT NULL REFERENCES jenis_sampah,
  berlaku_mulai date NOT NULL, harga_lama integer, harga_baru integer NOT NULL, dicatat timestamptz NOT NULL DEFAULT now()
);
CREATE FUNCTION simpan_perubahan_harga() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO riwayat_perubahan_harga(jenis_sampah_id,berlaku_mulai,harga_lama,harga_baru)
  VALUES(NEW.jenis_sampah_id,NEW.berlaku_mulai,OLD.harga_per_kg,NEW.harga_per_kg);
  RETURN NEW;
END $$;
CREATE TRIGGER histori_harga AFTER INSERT OR UPDATE OF harga_per_kg ON harga_sampah
FOR EACH ROW EXECUTE FUNCTION simpan_perubahan_harga();
ALTER TABLE harga_sampah DROP CONSTRAINT harga_sampah_harga_per_kg_check, ADD CHECK(harga_per_kg>=0);
ALTER TABLE detail_setoran DROP CONSTRAINT detail_setoran_harga_per_kg_check, ADD CHECK(harga_per_kg>=0);
CREATE UNIQUE INDEX jenis_nama_normal ON jenis_sampah(lower(trim(nama)));
CREATE OR REPLACE VIEW v_riwayat_setoran AS  SELECT s.id AS setoran_id,
    ((('TRX-'::text || to_char((s.tanggal_setoran)::timestamp with time zone, 'DDMMYY'::text)) || '-'::text) || lpad((s.id)::text, GREATEST(3, length((s.id)::text)), '0'::text)) AS kode_setoran,
    s.tanggal_setoran,
    s.dicatat_pada,
    s.nasabah_id,
    n.kode_akun AS kode_nasabah,
    n.nama AS nama_nasabah,
    s.pengelola_id,
    p.nama AS nama_pengelola,
    string_agg(j.nama, ', '::text ORDER BY j.nama) AS jenis_sampah,
    sum(d.berat_kg) AS berat_kg,
    sum(d.subtotal_rp) AS nilai_setoran_rp,
    'Terverifikasi'::text AS status, s.metode_penerimaan
   FROM ((((setoran s
     JOIN akun n ON ((n.id = s.nasabah_id)))
     JOIN akun p ON ((p.id = s.pengelola_id)))
     JOIN detail_setoran d ON ((d.setoran_id = s.id)))
     JOIN jenis_sampah j ON ((j.id = d.jenis_sampah_id)))
  GROUP BY s.id, n.id, p.id;

CREATE TABLE penarikan_saldo (
  ref uuid PRIMARY KEY, nasabah_id bigint NOT NULL REFERENCES akun(id),
  kunci uuid NOT NULL, business_id text NOT NULL, percobaan integer NOT NULL DEFAULT 0, payload_hash text NOT NULL, nominal bigint NOT NULL CHECK(nominal>0),
  channel text NOT NULL, tujuan text NOT NULL, tujuan_hash text NOT NULL, akhir text NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','unknown','processing','pending_compliance','succeeded','failed','reversed')),
  payout_id text UNIQUE, failure_code text, provider_updated timestamptz, dibuat timestamptz NOT NULL DEFAULT now(), diperbarui timestamptz NOT NULL DEFAULT now(),
  berikutnya timestamptz NOT NULL DEFAULT now(), dikirim timestamptz,
  UNIQUE(nasabah_id,kunci)
);
CREATE INDEX penarikan_antrian ON penarikan_saldo(berikutnya) WHERE status NOT IN ('failed','reversed');
CREATE INDEX penarikan_nasabah ON penarikan_saldo(nasabah_id,dibuat DESC);
CREATE TABLE mutasi_penarikan (
  ref uuid REFERENCES penarikan_saldo, jenis text CHECK(jenis IN ('debit','reversal')),
  dibuat timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(ref,jenis)
);
CREATE TABLE payout_rate (
  nasabah_id bigint PRIMARY KEY REFERENCES akun, mulai timestamptz NOT NULL, jumlah integer NOT NULL
);
CREATE TABLE payout_event (
  ref uuid REFERENCES penarikan_saldo, payout_id text NOT NULL, status text NOT NULL,
  diterima timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(ref,payout_id,status)
);
-- Setiap setoran digital adalah satu kredit dalam ledger, termasuk data historis.
CREATE VIEW v_mutasi_saldo AS
SELECT s.nasabah_id, s.id AS setoran_id, NULL::uuid AS ref,'setoran'::text AS jenis,
       sum(d.subtotal_rp) AS nominal,s.dicatat_pada AS dibuat
FROM setoran s JOIN detail_setoran d ON d.setoran_id=s.id WHERE s.metode_penerimaan='tabungan' GROUP BY s.id
UNION ALL
SELECT p.nasabah_id,NULL,p.ref,m.jenis,CASE WHEN m.jenis='debit' THEN -p.nominal ELSE p.nominal END,m.dibuat
FROM mutasi_penarikan m JOIN penarikan_saldo p ON p.ref=m.ref;

CREATE OR REPLACE VIEW v_saldo_nasabah AS
SELECT n.id AS nasabah_id,n.kode_akun AS kode_nasabah,n.nama,
 b.buku-h.cadangan AS saldo_rp,w.total_kg,w.kg_tahun_ini,b.buku AS saldo_buku_rp,h.cadangan AS dicadangkan_rp
FROM akun n
CROSS JOIN LATERAL (SELECT coalesce(sum(nominal),0) AS buku FROM v_mutasi_saldo WHERE nasabah_id=n.id) b
CROSS JOIN LATERAL (SELECT coalesce(sum(nominal),0) AS cadangan FROM penarikan_saldo WHERE nasabah_id=n.id
 AND status IN ('pending','unknown','processing','pending_compliance')) h
CROSS JOIN LATERAL (SELECT coalesce(sum(berat_kg),0) AS total_kg,
 coalesce(sum(berat_kg) FILTER (WHERE extract(year FROM tanggal_setoran)=extract(year FROM now() AT TIME ZONE 'Asia/Jakarta')),0) AS kg_tahun_ini
 FROM v_riwayat_setoran WHERE nasabah_id=n.id) w WHERE n.peran='nasabah';
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM saldo_sebelum a FULL JOIN v_saldo_nasabah b USING(nasabah_id)
 WHERE a.saldo_rp IS DISTINCT FROM b.saldo_rp) THEN RAISE EXCEPTION 'Saldo historis berubah'; END IF;
END $$;
