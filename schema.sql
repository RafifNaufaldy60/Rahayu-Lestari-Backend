--
-- PostgreSQL database dump
--

\restrict UirXBxz7hxL9QN73L5MXPk8Aj2GopNa84KgPqzxavucn11dZeDcCKeIAONhjE1Z

-- Dumped from database version 18.7 (1a43115)
-- Dumped by pg_dump version 18.6

-- Started on 2026-12-15 12:23:26

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- TOC entry 249 (class 1255 OID 32777)
-- Name: catat_setoran(bigint, bigint, date, uuid, jsonb); Type: FUNCTION; Schema: public; Owner: neondb_owner
--

CREATE FUNCTION public.catat_setoran(p_pengelola_id bigint, p_nasabah_id bigint, p_tanggal date, p_kunci uuid, p_item jsonb) RETURNS bigint
    LANGUAGE plpgsql
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE
    v_id bigint;
    v_jumlah integer;
BEGIN
    IF p_tanggal IS NULL OR p_tanggal > (now() AT TIME ZONE 'Asia/Jakarta')::date THEN
        RAISE EXCEPTION 'Tanggal setoran harus diisi dan tidak boleh di masa depan.';
    END IF;
    IF jsonb_typeof(p_item) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Rincian harus berupa daftar hasil penimbangan.';
    END IF;
    IF jsonb_array_length(p_item) = 0 THEN
        RAISE EXCEPTION 'Setoran memerlukan sedikitnya satu jenis sampah.';
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_to_recordset(p_item) AS i(jenis_sampah_id integer, berat_kg numeric)
        WHERE i.jenis_sampah_id IS NULL OR i.berat_kg IS NULL
            OR NOT (i.berat_kg > 0 AND i.berat_kg < 1000000000)
            OR i.berat_kg <> round(i.berat_kg, 3)
    ) THEN
        RAISE EXCEPTION 'Periksa jenis sampah dan berat positif (maksimal tiga desimal).';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM akun WHERE id = p_pengelola_id AND peran = 'pengelola' AND aktif)
       OR NOT EXISTS (SELECT 1 FROM akun WHERE id = p_nasabah_id AND peran = 'nasabah' AND aktif) THEN
        RAISE EXCEPTION 'Pilih akun pengelola dan nasabah yang aktif.';
    END IF;

    INSERT INTO setoran (nasabah_id, pengelola_id, tanggal_setoran, kunci_permintaan)
    VALUES (p_nasabah_id, p_pengelola_id, p_tanggal, p_kunci)
    RETURNING id INTO v_id;

    INSERT INTO detail_setoran (setoran_id, jenis_sampah_id, berat_kg, harga_per_kg)
    SELECT v_id, i.jenis_sampah_id, i.berat_kg, h.harga_per_kg
    FROM jsonb_to_recordset(p_item) AS i(jenis_sampah_id integer, berat_kg numeric)
    JOIN LATERAL (
        SELECT harga_per_kg FROM harga_sampah
        WHERE jenis_sampah_id = i.jenis_sampah_id AND berlaku_mulai <= p_tanggal
        ORDER BY berlaku_mulai DESC LIMIT 1
    ) AS h ON true;

    GET DIAGNOSTICS v_jumlah = ROW_COUNT;
    IF v_jumlah <> jsonb_array_length(p_item) THEN
        RAISE EXCEPTION 'Jenis sampah atau tarif per kg belum tersedia pada tanggal setoran.';
    END IF;
    RETURN v_id;
END;
$$;


ALTER FUNCTION public.catat_setoran(p_pengelola_id bigint, p_nasabah_id bigint, p_tanggal date, p_kunci uuid, p_item jsonb) OWNER TO neondb_owner;

--
-- TOC entry 250 (class 1255 OID 73760)
-- Name: simpan_perubahan_harga(); Type: FUNCTION; Schema: public; Owner: neondb_owner
--

CREATE FUNCTION public.simpan_perubahan_harga() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  INSERT INTO riwayat_perubahan_harga(jenis_sampah_id,berlaku_mulai,harga_lama,harga_baru)
  VALUES(NEW.jenis_sampah_id,NEW.berlaku_mulai,OLD.harga_per_kg,NEW.harga_per_kg);
  RETURN NEW;
END $$;


ALTER FUNCTION public.simpan_perubahan_harga() OWNER TO neondb_owner;

--
-- TOC entry 251 (class 1255 OID 73905)
-- Name: stop_dispatch(); Type: FUNCTION; Schema: public; Owner: neondb_owner
--

CREATE FUNCTION public.stop_dispatch() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
 IF (TG_OP='INSERT' AND NEW.sumber='xendit_test') OR (TG_OP='UPDATE' AND NEW.percobaan<>OLD.percobaan) THEN
 RAISE EXCEPTION 'Pengiriman payout otomatis dinonaktifkan'; END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION public.stop_dispatch() OWNER TO neondb_owner;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- TOC entry 221 (class 1259 OID 32778)
-- Name: akun; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.akun (
    id bigint NOT NULL,
    peran text NOT NULL,
    kode_akun text GENERATED ALWAYS AS ((
CASE
    WHEN (peran = 'nasabah'::text) THEN 'NSB-'::text
    ELSE 'PGL-'::text
END || lpad((id)::text, GREATEST(5, length((id)::text)), '0'::text))) STORED,
    nama text NOT NULL,
    email text NOT NULL,
    nomor_whatsapp text,
    password_hash text NOT NULL,
    aktif boolean DEFAULT true NOT NULL,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    is_ketua boolean DEFAULT false NOT NULL,
    status_akun text DEFAULT 'pending'::text NOT NULL,
    diperiksa_oleh bigint,
    diputuskan_pada timestamp with time zone,
    alasan_penolakan text,
    login_failed_attempts integer DEFAULT 0 NOT NULL,
    login_locked_until timestamp with time zone,
    CONSTRAINT akun_email_check CHECK (((email = btrim(email)) AND (email <> ''::text))),
    CONSTRAINT akun_keputusan_check CHECK ((((diperiksa_oleh IS NULL) AND (diputuskan_pada IS NULL) AND (alasan_penolakan IS NULL)) OR ((diperiksa_oleh IS NOT NULL) AND (diputuskan_pada IS NOT NULL) AND (((status_akun = 'active'::text) AND (alasan_penolakan IS NULL)) OR ((status_akun = 'ditolak'::text) AND (alasan_penolakan IS NOT NULL) AND ((length(btrim(alasan_penolakan)) >= 1) AND (length(btrim(alasan_penolakan)) <= 1000))))))),
    CONSTRAINT akun_ketua_peran_check CHECK (((NOT is_ketua) OR (peran = 'pengelola'::text))),
    CONSTRAINT akun_login_attempts_check CHECK (((login_failed_attempts >= 0) AND (login_failed_attempts <= 5))),
    CONSTRAINT akun_login_lock_check CHECK ((((login_failed_attempts < 5) AND (login_locked_until IS NULL)) OR ((login_failed_attempts = 5) AND (login_locked_until IS NOT NULL)))),
    CONSTRAINT akun_nama_check CHECK ((btrim(nama) <> ''::text)),
    CONSTRAINT akun_password_hash_check CHECK ((btrim(password_hash) <> ''::text)),
    CONSTRAINT akun_peran_check CHECK ((peran = ANY (ARRAY['nasabah'::text, 'pengelola'::text]))),
    CONSTRAINT akun_status_akun_check CHECK ((status_akun = ANY (ARRAY['active'::text, 'pending'::text, 'ditolak'::text])))
);
ALTER TABLE ONLY public.akun ALTER COLUMN id SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN peran SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN kode_akun SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN nama SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN email SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN nomor_whatsapp SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN password_hash SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN aktif SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN dibuat_pada SET (pg_attver=39914688);
ALTER TABLE ONLY public.akun ALTER COLUMN is_ketua SET (pg_attver=45778464);
ALTER TABLE ONLY public.akun ALTER COLUMN status_akun SET (pg_attver=45779856);
ALTER TABLE ONLY public.akun ALTER COLUMN diperiksa_oleh SET (pg_attver=45780304);
ALTER TABLE ONLY public.akun ALTER COLUMN diputuskan_pada SET (pg_attver=45781184);
ALTER TABLE ONLY public.akun ALTER COLUMN alasan_penolakan SET (pg_attver=45781640);
ALTER TABLE ONLY public.akun ALTER COLUMN login_failed_attempts SET (pg_attver=46269976);
ALTER TABLE ONLY public.akun ALTER COLUMN login_locked_until SET (pg_attver=46271320);


ALTER TABLE public.akun OWNER TO neondb_owner;

--
-- TOC entry 222 (class 1259 OID 32797)
-- Name: akun_id_seq; Type: SEQUENCE; Schema: public; Owner: neondb_owner
--

ALTER TABLE public.akun ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.akun_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 223 (class 1259 OID 32798)
-- Name: detail_setoran; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.detail_setoran (
    setoran_id bigint NOT NULL,
    jenis_sampah_id integer NOT NULL,
    berat_kg numeric(12,3) NOT NULL,
    harga_per_kg integer NOT NULL,
    subtotal_rp numeric(22,0) GENERATED ALWAYS AS (round((berat_kg * (harga_per_kg)::numeric), 0)) STORED,
    CONSTRAINT detail_setoran_berat_kg_check CHECK (((berat_kg > (0)::numeric) AND (berat_kg <> 'NaN'::numeric))),
    CONSTRAINT detail_setoran_harga_per_kg_check CHECK ((harga_per_kg >= 0))
);
ALTER TABLE ONLY public.detail_setoran ALTER COLUMN setoran_id SET (pg_attver=39949928);
ALTER TABLE ONLY public.detail_setoran ALTER COLUMN jenis_sampah_id SET (pg_attver=39949928);
ALTER TABLE ONLY public.detail_setoran ALTER COLUMN berat_kg SET (pg_attver=39949928);
ALTER TABLE ONLY public.detail_setoran ALTER COLUMN harga_per_kg SET (pg_attver=39949928);
ALTER TABLE ONLY public.detail_setoran ALTER COLUMN subtotal_rp SET (pg_attver=39949928);


ALTER TABLE public.detail_setoran OWNER TO neondb_owner;

--
-- TOC entry 224 (class 1259 OID 32808)
-- Name: harga_sampah; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.harga_sampah (
    jenis_sampah_id integer NOT NULL,
    berlaku_mulai date NOT NULL,
    harga_per_kg integer NOT NULL,
    CONSTRAINT harga_sampah_harga_per_kg_check CHECK ((harga_per_kg >= 0))
);
ALTER TABLE ONLY public.harga_sampah ALTER COLUMN jenis_sampah_id SET (pg_attver=39965648);
ALTER TABLE ONLY public.harga_sampah ALTER COLUMN berlaku_mulai SET (pg_attver=39965648);
ALTER TABLE ONLY public.harga_sampah ALTER COLUMN harga_per_kg SET (pg_attver=39965648);


ALTER TABLE public.harga_sampah OWNER TO neondb_owner;

--
-- TOC entry 225 (class 1259 OID 32815)
-- Name: jadwal_layanan; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.jadwal_layanan (
    id bigint NOT NULL,
    layanan_kode text NOT NULL,
    tanggal date NOT NULL,
    jam_mulai time without time zone,
    jam_selesai time without time zone,
    tersedia boolean DEFAULT true NOT NULL,
    catatan text,
    pengelola_id bigint NOT NULL,
    peran_pengelola text GENERATED ALWAYS AS ('pengelola'::text) STORED,
    CONSTRAINT jadwal_layanan_check CHECK ((((jam_mulai IS NOT NULL) AND (jam_selesai IS NOT NULL) AND (jam_selesai > jam_mulai)) OR ((NOT tersedia) AND (jam_mulai IS NULL) AND (jam_selesai IS NULL))))
);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN id SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN layanan_kode SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN tanggal SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN jam_mulai SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN jam_selesai SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN tersedia SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN catatan SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN pengelola_id SET (pg_attver=39975128);
ALTER TABLE ONLY public.jadwal_layanan ALTER COLUMN peran_pengelola SET (pg_attver=39975128);


ALTER TABLE public.jadwal_layanan OWNER TO neondb_owner;

--
-- TOC entry 226 (class 1259 OID 32828)
-- Name: jadwal_layanan_id_seq; Type: SEQUENCE; Schema: public; Owner: neondb_owner
--

ALTER TABLE public.jadwal_layanan ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.jadwal_layanan_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 227 (class 1259 OID 32829)
-- Name: jenis_sampah; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.jenis_sampah (
    id integer NOT NULL,
    nama text NOT NULL,
    kategori text NOT NULL,
    panduan text NOT NULL,
    tampil boolean DEFAULT true NOT NULL,
    revisi integer DEFAULT 1 NOT NULL,
    foto bytea,
    foto_tipe text,
    diubah timestamp with time zone,
    CONSTRAINT jenis_sampah_foto_tipe_check CHECK ((foto_tipe = ANY (ARRAY['image/jpeg'::text, 'image/png'::text]))),
    CONSTRAINT jenis_sampah_kategori_check CHECK ((kategori = ANY (ARRAY['Plastik'::text, 'Kertas'::text, 'Logam'::text, 'Kaca'::text, 'Lainnya'::text])))
);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN id SET (pg_attver=40002984);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN nama SET (pg_attver=40002984);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN kategori SET (pg_attver=40002984);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN panduan SET (pg_attver=40002984);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN tampil SET (pg_attver=57328768);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN revisi SET (pg_attver=57330064);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN foto SET (pg_attver=57331360);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN foto_tipe SET (pg_attver=57331808);
ALTER TABLE ONLY public.jenis_sampah ALTER COLUMN diubah SET (pg_attver=57332680);


ALTER TABLE public.jenis_sampah OWNER TO neondb_owner;

--
-- TOC entry 228 (class 1259 OID 32839)
-- Name: jenis_sampah_id_seq; Type: SEQUENCE; Schema: public; Owner: neondb_owner
--

ALTER TABLE public.jenis_sampah ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.jenis_sampah_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 229 (class 1259 OID 32840)
-- Name: layanan; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.layanan (
    kode text NOT NULL,
    nama text NOT NULL,
    lokasi_atau_area text,
    hari_rutin text,
    syarat text,
    CONSTRAINT layanan_kode_check CHECK ((kode = ANY (ARRAY['setoran_umum'::text, 'penimbangan'::text, 'penjemputan'::text])))
);
ALTER TABLE ONLY public.layanan ALTER COLUMN kode SET (pg_attver=40025792);
ALTER TABLE ONLY public.layanan ALTER COLUMN nama SET (pg_attver=40025792);
ALTER TABLE ONLY public.layanan ALTER COLUMN lokasi_atau_area SET (pg_attver=40025792);
ALTER TABLE ONLY public.layanan ALTER COLUMN hari_rutin SET (pg_attver=40025792);
ALTER TABLE ONLY public.layanan ALTER COLUMN syarat SET (pg_attver=40025792);


ALTER TABLE public.layanan OWNER TO neondb_owner;

--
-- TOC entry 247 (class 1259 OID 73859)
-- Name: manual_destination_key; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.manual_destination_key (
    singleton boolean NOT NULL,
    secret bytea NOT NULL,
    CONSTRAINT manual_destination_key_singleton_check CHECK (singleton)
);
ALTER TABLE ONLY public.manual_destination_key ALTER COLUMN singleton SET (pg_attver=57525592);
ALTER TABLE ONLY public.manual_destination_key ALTER COLUMN secret SET (pg_attver=57525592);


ALTER TABLE public.manual_destination_key OWNER TO neondb_owner;

--
-- TOC entry 243 (class 1259 OID 73806)
-- Name: mutasi_penarikan; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.mutasi_penarikan (
    ref uuid NOT NULL,
    jenis text NOT NULL,
    dibuat timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT mutasi_penarikan_jenis_check CHECK ((jenis = ANY (ARRAY['debit'::text, 'reversal'::text])))
);
ALTER TABLE ONLY public.mutasi_penarikan ALTER COLUMN ref SET (pg_attver=57439128);
ALTER TABLE ONLY public.mutasi_penarikan ALTER COLUMN jenis SET (pg_attver=57439128);
ALTER TABLE ONLY public.mutasi_penarikan ALTER COLUMN dibuat SET (pg_attver=57439128);


ALTER TABLE public.mutasi_penarikan OWNER TO neondb_owner;

--
-- TOC entry 245 (class 1259 OID 73836)
-- Name: payout_event; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.payout_event (
    ref uuid NOT NULL,
    payout_id text NOT NULL,
    status text NOT NULL,
    diterima timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.payout_event ALTER COLUMN ref SET (pg_attver=57477168);
ALTER TABLE ONLY public.payout_event ALTER COLUMN payout_id SET (pg_attver=57477168);
ALTER TABLE ONLY public.payout_event ALTER COLUMN status SET (pg_attver=57477168);
ALTER TABLE ONLY public.payout_event ALTER COLUMN diterima SET (pg_attver=57477168);


ALTER TABLE public.payout_event OWNER TO neondb_owner;

--
-- TOC entry 244 (class 1259 OID 73823)
-- Name: payout_rate; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.payout_rate (
    nasabah_id bigint NOT NULL,
    mulai timestamp with time zone NOT NULL,
    jumlah integer NOT NULL
);
ALTER TABLE ONLY public.payout_rate ALTER COLUMN nasabah_id SET (pg_attver=57463016);
ALTER TABLE ONLY public.payout_rate ALTER COLUMN mulai SET (pg_attver=57463016);
ALTER TABLE ONLY public.payout_rate ALTER COLUMN jumlah SET (pg_attver=57463016);


ALTER TABLE public.payout_rate OWNER TO neondb_owner;

--
-- TOC entry 248 (class 1259 OID 73882)
-- Name: penarikan_audit; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.penarikan_audit (
    ref uuid NOT NULL,
    status text NOT NULL,
    aktor bigint NOT NULL,
    catatan text,
    waktu timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.penarikan_audit ALTER COLUMN ref SET (pg_attver=57565552);
ALTER TABLE ONLY public.penarikan_audit ALTER COLUMN status SET (pg_attver=57565552);
ALTER TABLE ONLY public.penarikan_audit ALTER COLUMN aktor SET (pg_attver=57565552);
ALTER TABLE ONLY public.penarikan_audit ALTER COLUMN catatan SET (pg_attver=57565552);
ALTER TABLE ONLY public.penarikan_audit ALTER COLUMN waktu SET (pg_attver=57565552);


ALTER TABLE public.penarikan_audit OWNER TO neondb_owner;

--
-- TOC entry 242 (class 1259 OID 73766)
-- Name: penarikan_saldo; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.penarikan_saldo (
    ref uuid NOT NULL,
    nasabah_id bigint NOT NULL,
    kunci uuid NOT NULL,
    business_id text,
    percobaan integer DEFAULT 0 NOT NULL,
    payload_hash text NOT NULL,
    nominal bigint NOT NULL,
    channel text NOT NULL,
    tujuan text NOT NULL,
    tujuan_hash text NOT NULL,
    akhir text NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    payout_id text,
    failure_code text,
    provider_updated timestamp with time zone,
    dibuat timestamp with time zone DEFAULT now() NOT NULL,
    diperbarui timestamp with time zone DEFAULT now() NOT NULL,
    berikutnya timestamp with time zone DEFAULT now() NOT NULL,
    dikirim timestamp with time zone,
    sumber text DEFAULT 'xendit_test'::text NOT NULL,
    metode text,
    saldo_awal numeric,
    alasan text,
    petugas bigint,
    CONSTRAINT penarikan_saldo_check CHECK ((((sumber = 'xendit_test'::text) AND (business_id IS NOT NULL) AND (status = ANY (ARRAY['pending'::text, 'unknown'::text, 'pending_compliance'::text, 'processing'::text, 'succeeded'::text, 'failed'::text, 'reversed'::text]))) OR ((sumber = 'manual'::text) AND (business_id IS NULL) AND (metode IS NOT NULL) AND (metode = ANY (ARRAY['bank'::text, 'wallet'::text, 'tunai'::text])) AND (saldo_awal >= (nominal)::numeric) AND (status = ANY (ARRAY['pending'::text, 'approved'::text, 'processing'::text, 'ready_for_pickup'::text, 'completed'::text, 'rejected'::text]))))),
    CONSTRAINT penarikan_saldo_nominal_check CHECK ((nominal > 0))
);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN ref SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN nasabah_id SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN kunci SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN business_id SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN percobaan SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN payload_hash SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN nominal SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN channel SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN tujuan SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN tujuan_hash SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN akhir SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN status SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN payout_id SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN failure_code SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN provider_updated SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN dibuat SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN diperbarui SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN berikutnya SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN dikirim SET (pg_attver=57384200);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN sumber SET (pg_attver=57551904);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN metode SET (pg_attver=57553256);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN saldo_awal SET (pg_attver=57553704);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN alasan SET (pg_attver=57554152);
ALTER TABLE ONLY public.penarikan_saldo ALTER COLUMN petugas SET (pg_attver=57554600);


ALTER TABLE public.penarikan_saldo OWNER TO neondb_owner;

--
-- TOC entry 237 (class 1259 OID 32945)
-- Name: pengajuan_penjemputan; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.pengajuan_penjemputan (
    id bigint NOT NULL,
    nasabah_id bigint NOT NULL,
    alamat_penjemputan text NOT NULL,
    nomor_whatsapp text NOT NULL,
    tanggal_diminta date NOT NULL,
    perkiraan_berat_kg numeric(12,3),
    catatan_nasabah text,
    status text DEFAULT 'menunggu'::text NOT NULL,
    jadwal_layanan_id bigint,
    pengelola_id bigint,
    catatan_pengelola text,
    diajukan_pada timestamp with time zone DEFAULT now() NOT NULL,
    diproses_pada timestamp with time zone,
    peran_nasabah text GENERATED ALWAYS AS ('nasabah'::text) STORED,
    peran_pengelola text GENERATED ALWAYS AS ('pengelola'::text) STORED,
    CONSTRAINT pengajuan_penjemputan_alamat_penjemputan_check CHECK ((btrim(alamat_penjemputan) <> ''::text)),
    CONSTRAINT pengajuan_penjemputan_nomor_whatsapp_check CHECK ((btrim(nomor_whatsapp) <> ''::text)),
    CONSTRAINT pengajuan_penjemputan_perkiraan_berat_kg_check CHECK (((perkiraan_berat_kg > (0)::numeric) AND (perkiraan_berat_kg <> 'NaN'::numeric))),
    CONSTRAINT pengajuan_penjemputan_status_check CHECK ((status = ANY (ARRAY['menunggu'::text, 'disetujui'::text, 'ditolak'::text, 'selesai'::text])))
);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN id SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN nasabah_id SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN alamat_penjemputan SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN nomor_whatsapp SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN tanggal_diminta SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN perkiraan_berat_kg SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN catatan_nasabah SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN status SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN jadwal_layanan_id SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN pengelola_id SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN catatan_pengelola SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN diajukan_pada SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN diproses_pada SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN peran_nasabah SET (pg_attver=41546624);
ALTER TABLE ONLY public.pengajuan_penjemputan ALTER COLUMN peran_pengelola SET (pg_attver=41546624);


ALTER TABLE public.pengajuan_penjemputan OWNER TO neondb_owner;

--
-- TOC entry 236 (class 1259 OID 32944)
-- Name: pengajuan_penjemputan_id_seq; Type: SEQUENCE; Schema: public; Owner: neondb_owner
--

ALTER TABLE public.pengajuan_penjemputan ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.pengajuan_penjemputan_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 241 (class 1259 OID 73744)
-- Name: riwayat_perubahan_harga; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.riwayat_perubahan_harga (
    id bigint NOT NULL,
    jenis_sampah_id integer NOT NULL,
    berlaku_mulai date NOT NULL,
    harga_lama integer,
    harga_baru integer NOT NULL,
    dicatat timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.riwayat_perubahan_harga ALTER COLUMN id SET (pg_attver=57342288);
ALTER TABLE ONLY public.riwayat_perubahan_harga ALTER COLUMN jenis_sampah_id SET (pg_attver=57342288);
ALTER TABLE ONLY public.riwayat_perubahan_harga ALTER COLUMN berlaku_mulai SET (pg_attver=57342288);
ALTER TABLE ONLY public.riwayat_perubahan_harga ALTER COLUMN harga_lama SET (pg_attver=57342288);
ALTER TABLE ONLY public.riwayat_perubahan_harga ALTER COLUMN harga_baru SET (pg_attver=57342288);
ALTER TABLE ONLY public.riwayat_perubahan_harga ALTER COLUMN dicatat SET (pg_attver=57342288);


ALTER TABLE public.riwayat_perubahan_harga OWNER TO neondb_owner;

--
-- TOC entry 240 (class 1259 OID 73743)
-- Name: riwayat_perubahan_harga_id_seq; Type: SEQUENCE; Schema: public; Owner: neondb_owner
--

ALTER TABLE public.riwayat_perubahan_harga ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.riwayat_perubahan_harga_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 238 (class 1259 OID 41465)
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.schema_migrations (
    nama text NOT NULL,
    checksum text NOT NULL,
    diterapkan_pada timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.schema_migrations ALTER COLUMN nama SET (pg_attver=43783888);
ALTER TABLE ONLY public.schema_migrations ALTER COLUMN checksum SET (pg_attver=43783888);
ALTER TABLE ONLY public.schema_migrations ALTER COLUMN diterapkan_pada SET (pg_attver=43783888);


ALTER TABLE public.schema_migrations OWNER TO neondb_owner;

--
-- TOC entry 239 (class 1259 OID 41476)
-- Name: sesi_login; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.sesi_login (
    token_hash text NOT NULL,
    akun_id bigint NOT NULL,
    dibuat_pada timestamp with time zone DEFAULT now() NOT NULL,
    kedaluwarsa_pada timestamp with time zone NOT NULL,
    CONSTRAINT sesi_login_check CHECK ((kedaluwarsa_pada > dibuat_pada)),
    CONSTRAINT sesi_login_token_hash_check CHECK ((token_hash ~ '^[a-f0-9]{64}$'::text))
);
ALTER TABLE ONLY public.sesi_login ALTER COLUMN token_hash SET (pg_attver=43801224);
ALTER TABLE ONLY public.sesi_login ALTER COLUMN akun_id SET (pg_attver=43801224);
ALTER TABLE ONLY public.sesi_login ALTER COLUMN dibuat_pada SET (pg_attver=43801224);
ALTER TABLE ONLY public.sesi_login ALTER COLUMN kedaluwarsa_pada SET (pg_attver=43801224);


ALTER TABLE public.sesi_login OWNER TO neondb_owner;

--
-- TOC entry 230 (class 1259 OID 32848)
-- Name: setoran; Type: TABLE; Schema: public; Owner: neondb_owner
--

CREATE TABLE public.setoran (
    id bigint NOT NULL,
    nasabah_id bigint NOT NULL,
    pengelola_id bigint NOT NULL,
    tanggal_setoran date NOT NULL,
    dicatat_pada timestamp with time zone DEFAULT now() NOT NULL,
    kunci_permintaan uuid NOT NULL,
    peran_nasabah text GENERATED ALWAYS AS ('nasabah'::text) STORED,
    peran_pengelola text GENERATED ALWAYS AS ('pengelola'::text) STORED,
    pengajuan_penjemputan_id bigint,
    payload_hash text,
    metode_penerimaan text DEFAULT 'tabungan'::text NOT NULL,
    CONSTRAINT setoran_metode_penerimaan_check CHECK ((metode_penerimaan = ANY (ARRAY['tunai'::text, 'tabungan'::text]))),
    CONSTRAINT setoran_payload_hash_check CHECK ((payload_hash ~ '^[a-f0-9]{64}$'::text))
);
ALTER TABLE ONLY public.setoran ALTER COLUMN id SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN nasabah_id SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN pengelola_id SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN tanggal_setoran SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN dicatat_pada SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN kunci_permintaan SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN peran_nasabah SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN peran_pengelola SET (pg_attver=40058592);
ALTER TABLE ONLY public.setoran ALTER COLUMN pengajuan_penjemputan_id SET (pg_attver=41600184);
ALTER TABLE ONLY public.setoran ALTER COLUMN payload_hash SET (pg_attver=43829408);
ALTER TABLE ONLY public.setoran ALTER COLUMN metode_penerimaan SET (pg_attver=57324600);


ALTER TABLE public.setoran OWNER TO neondb_owner;

--
-- TOC entry 231 (class 1259 OID 32862)
-- Name: setoran_id_seq; Type: SEQUENCE; Schema: public; Owner: neondb_owner
--

ALTER TABLE public.setoran ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.setoran_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 232 (class 1259 OID 32863)
-- Name: v_harga_terkini; Type: VIEW; Schema: public; Owner: neondb_owner
--

CREATE VIEW public.v_harga_terkini AS
 SELECT j.id,
    j.nama,
    j.kategori,
    j.panduan,
    h.harga_per_kg,
    h.berlaku_mulai
   FROM (public.jenis_sampah j
     LEFT JOIN LATERAL ( SELECT harga_sampah.harga_per_kg,
            harga_sampah.berlaku_mulai
           FROM public.harga_sampah
          WHERE ((harga_sampah.jenis_sampah_id = j.id) AND (harga_sampah.berlaku_mulai <= ((now() AT TIME ZONE 'Asia/Jakarta'::text))::date))
          ORDER BY harga_sampah.berlaku_mulai DESC
         LIMIT 1) h ON (true));


ALTER VIEW public.v_harga_terkini OWNER TO neondb_owner;

--
-- TOC entry 246 (class 1259 OID 73853)
-- Name: v_mutasi_saldo; Type: VIEW; Schema: public; Owner: neondb_owner
--

CREATE VIEW public.v_mutasi_saldo AS
SELECT
    NULL::bigint AS nasabah_id,
    NULL::bigint AS setoran_id,
    NULL::uuid AS ref,
    NULL::text AS jenis,
    NULL::numeric AS nominal,
    NULL::timestamp with time zone AS dibuat;


ALTER VIEW public.v_mutasi_saldo OWNER TO neondb_owner;

--
-- TOC entry 233 (class 1259 OID 32868)
-- Name: v_riwayat_setoran; Type: VIEW; Schema: public; Owner: neondb_owner
--

CREATE VIEW public.v_riwayat_setoran AS
SELECT
    NULL::bigint AS setoran_id,
    NULL::text AS kode_setoran,
    NULL::date AS tanggal_setoran,
    NULL::timestamp with time zone AS dicatat_pada,
    NULL::bigint AS nasabah_id,
    NULL::text AS kode_nasabah,
    NULL::text AS nama_nasabah,
    NULL::bigint AS pengelola_id,
    NULL::text AS nama_pengelola,
    NULL::text AS jenis_sampah,
    NULL::numeric AS berat_kg,
    NULL::numeric AS nilai_setoran_rp,
    NULL::text AS status,
    NULL::text AS metode_penerimaan;


ALTER VIEW public.v_riwayat_setoran OWNER TO neondb_owner;

--
-- TOC entry 234 (class 1259 OID 32872)
-- Name: v_ringkasan_pengelola; Type: VIEW; Schema: public; Owner: neondb_owner
--

CREATE VIEW public.v_ringkasan_pengelola AS
 WITH kalender AS (
         SELECT ((now() AT TIME ZONE 'Asia/Jakarta'::text))::date AS hari_ini
        )
 SELECT k.hari_ini,
    x.nilai_hari_ini_rp,
    x.berat_hari_ini_kg,
    x.transaksi_hari_ini,
    ( SELECT count(*) AS count
           FROM public.akun
          WHERE ((akun.peran = 'nasabah'::text) AND akun.aktif)) AS nasabah_aktif,
    ( SELECT count(DISTINCT jadwal_layanan.tanggal) AS count
           FROM public.jadwal_layanan
          WHERE (jadwal_layanan.tersedia AND (jadwal_layanan.tanggal >= (date_trunc('week'::text, (k.hari_ini)::timestamp without time zone))::date) AND (jadwal_layanan.tanggal < ((date_trunc('week'::text, (k.hari_ini)::timestamp without time zone))::date + 7)))) AS hari_tersedia_minggu_ini
   FROM (kalender k
     CROSS JOIN LATERAL ( SELECT COALESCE(sum(v_riwayat_setoran.nilai_setoran_rp), (0)::numeric) AS nilai_hari_ini_rp,
            COALESCE(sum(v_riwayat_setoran.berat_kg), (0)::numeric) AS berat_hari_ini_kg,
            count(*) AS transaksi_hari_ini
           FROM public.v_riwayat_setoran
          WHERE (v_riwayat_setoran.tanggal_setoran = k.hari_ini)) x);


ALTER VIEW public.v_ringkasan_pengelola OWNER TO neondb_owner;

--
-- TOC entry 235 (class 1259 OID 32877)
-- Name: v_saldo_nasabah; Type: VIEW; Schema: public; Owner: neondb_owner
--

CREATE VIEW public.v_saldo_nasabah AS
SELECT
    NULL::bigint AS nasabah_id,
    NULL::text AS kode_nasabah,
    NULL::text AS nama,
    NULL::numeric AS saldo_rp,
    NULL::numeric AS total_kg,
    NULL::numeric AS kg_tahun_ini,
    NULL::numeric AS saldo_buku_rp,
    NULL::numeric AS dicadangkan_rp;


ALTER VIEW public.v_saldo_nasabah OWNER TO neondb_owner;

--
-- TOC entry 3424 (class 2606 OID 32882)
-- Name: akun akun_id_peran_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.akun
    ADD CONSTRAINT akun_id_peran_key UNIQUE (id, peran);


--
-- TOC entry 3426 (class 2606 OID 32884)
-- Name: akun akun_kode_akun_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.akun
    ADD CONSTRAINT akun_kode_akun_key UNIQUE (kode_akun);


--
-- TOC entry 3429 (class 2606 OID 32886)
-- Name: akun akun_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.akun
    ADD CONSTRAINT akun_pkey PRIMARY KEY (id);


--
-- TOC entry 3431 (class 2606 OID 32888)
-- Name: detail_setoran detail_setoran_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.detail_setoran
    ADD CONSTRAINT detail_setoran_pkey PRIMARY KEY (setoran_id, jenis_sampah_id);


--
-- TOC entry 3433 (class 2606 OID 32890)
-- Name: harga_sampah harga_sampah_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.harga_sampah
    ADD CONSTRAINT harga_sampah_pkey PRIMARY KEY (jenis_sampah_id, berlaku_mulai);


--
-- TOC entry 3435 (class 2606 OID 32892)
-- Name: jadwal_layanan jadwal_layanan_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.jadwal_layanan
    ADD CONSTRAINT jadwal_layanan_pkey PRIMARY KEY (id);


--
-- TOC entry 3439 (class 2606 OID 32894)
-- Name: jenis_sampah jenis_sampah_nama_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.jenis_sampah
    ADD CONSTRAINT jenis_sampah_nama_key UNIQUE (nama);


--
-- TOC entry 3441 (class 2606 OID 32896)
-- Name: jenis_sampah jenis_sampah_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.jenis_sampah
    ADD CONSTRAINT jenis_sampah_pkey PRIMARY KEY (id);


--
-- TOC entry 3443 (class 2606 OID 32898)
-- Name: layanan layanan_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.layanan
    ADD CONSTRAINT layanan_pkey PRIMARY KEY (kode);


--
-- TOC entry 3482 (class 2606 OID 73868)
-- Name: manual_destination_key manual_destination_key_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.manual_destination_key
    ADD CONSTRAINT manual_destination_key_pkey PRIMARY KEY (singleton);


--
-- TOC entry 3476 (class 2606 OID 73817)
-- Name: mutasi_penarikan mutasi_penarikan_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.mutasi_penarikan
    ADD CONSTRAINT mutasi_penarikan_pkey PRIMARY KEY (ref, jenis);


--
-- TOC entry 3480 (class 2606 OID 73847)
-- Name: payout_event payout_event_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.payout_event
    ADD CONSTRAINT payout_event_pkey PRIMARY KEY (ref, payout_id, status);


--
-- TOC entry 3478 (class 2606 OID 73830)
-- Name: payout_rate payout_rate_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.payout_rate
    ADD CONSTRAINT payout_rate_pkey PRIMARY KEY (nasabah_id);


--
-- TOC entry 3484 (class 2606 OID 73893)
-- Name: penarikan_audit penarikan_audit_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_audit
    ADD CONSTRAINT penarikan_audit_pkey PRIMARY KEY (ref, status);


--
-- TOC entry 3470 (class 2606 OID 73798)
-- Name: penarikan_saldo penarikan_saldo_nasabah_id_kunci_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_saldo
    ADD CONSTRAINT penarikan_saldo_nasabah_id_kunci_key UNIQUE (nasabah_id, kunci);


--
-- TOC entry 3472 (class 2606 OID 73796)
-- Name: penarikan_saldo penarikan_saldo_payout_id_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_saldo
    ADD CONSTRAINT penarikan_saldo_payout_id_key UNIQUE (payout_id);


--
-- TOC entry 3474 (class 2606 OID 73794)
-- Name: penarikan_saldo penarikan_saldo_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_saldo
    ADD CONSTRAINT penarikan_saldo_pkey PRIMARY KEY (ref);


--
-- TOC entry 3453 (class 2606 OID 32968)
-- Name: pengajuan_penjemputan pengajuan_penjemputan_id_nasabah_id_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.pengajuan_penjemputan
    ADD CONSTRAINT pengajuan_penjemputan_id_nasabah_id_key UNIQUE (id, nasabah_id);


--
-- TOC entry 3455 (class 2606 OID 32966)
-- Name: pengajuan_penjemputan pengajuan_penjemputan_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.pengajuan_penjemputan
    ADD CONSTRAINT pengajuan_penjemputan_pkey PRIMARY KEY (id);


--
-- TOC entry 3465 (class 2606 OID 73754)
-- Name: riwayat_perubahan_harga riwayat_perubahan_harga_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.riwayat_perubahan_harga
    ADD CONSTRAINT riwayat_perubahan_harga_pkey PRIMARY KEY (id);


--
-- TOC entry 3459 (class 2606 OID 41475)
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (nama);


--
-- TOC entry 3463 (class 2606 OID 41489)
-- Name: sesi_login sesi_login_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.sesi_login
    ADD CONSTRAINT sesi_login_pkey PRIMARY KEY (token_hash);


--
-- TOC entry 3445 (class 2606 OID 32900)
-- Name: setoran setoran_kunci_permintaan_key; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.setoran
    ADD CONSTRAINT setoran_kunci_permintaan_key UNIQUE (kunci_permintaan);


--
-- TOC entry 3448 (class 2606 OID 32987)
-- Name: setoran setoran_pengajuan_unik; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.setoran
    ADD CONSTRAINT setoran_pengajuan_unik UNIQUE (pengajuan_penjemputan_id);


--
-- TOC entry 3450 (class 2606 OID 32902)
-- Name: setoran setoran_pkey; Type: CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.setoran
    ADD CONSTRAINT setoran_pkey PRIMARY KEY (id);


--
-- TOC entry 3422 (class 1259 OID 32903)
-- Name: akun_email_unik; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE UNIQUE INDEX akun_email_unik ON public.akun USING btree (lower(email));


--
-- TOC entry 3427 (class 1259 OID 49164)
-- Name: akun_pengajuan_pengelola; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX akun_pengajuan_pengelola ON public.akun USING btree (status_akun, id) WHERE ((peran = 'pengelola'::text) AND (NOT is_ketua));


--
-- TOC entry 3436 (class 1259 OID 32904)
-- Name: jadwal_tanggal; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX jadwal_tanggal ON public.jadwal_layanan USING btree (tanggal, layanan_kode);


--
-- TOC entry 3437 (class 1259 OID 73764)
-- Name: jenis_nama_normal; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE UNIQUE INDEX jenis_nama_normal ON public.jenis_sampah USING btree (lower(TRIM(BOTH FROM nama)));


--
-- TOC entry 3466 (class 1259 OID 73804)
-- Name: penarikan_antrian; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX penarikan_antrian ON public.penarikan_saldo USING btree (berikutnya) WHERE (status <> ALL (ARRAY['failed'::text, 'reversed'::text]));


--
-- TOC entry 3467 (class 1259 OID 73904)
-- Name: penarikan_manual_queue; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX penarikan_manual_queue ON public.penarikan_saldo USING btree (status, dibuat DESC) WHERE (sumber = 'manual'::text);


--
-- TOC entry 3468 (class 1259 OID 73805)
-- Name: penarikan_nasabah; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX penarikan_nasabah ON public.penarikan_saldo USING btree (nasabah_id, dibuat DESC);


--
-- TOC entry 3456 (class 1259 OID 32984)
-- Name: pengajuan_per_nasabah; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX pengajuan_per_nasabah ON public.pengajuan_penjemputan USING btree (nasabah_id, diajukan_pada DESC);


--
-- TOC entry 3457 (class 1259 OID 32985)
-- Name: pengajuan_per_status; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX pengajuan_per_status ON public.pengajuan_penjemputan USING btree (status, diajukan_pada DESC);


--
-- TOC entry 3460 (class 1259 OID 41495)
-- Name: sesi_login_akun; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX sesi_login_akun ON public.sesi_login USING btree (akun_id);


--
-- TOC entry 3461 (class 1259 OID 41496)
-- Name: sesi_login_kedaluwarsa; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX sesi_login_kedaluwarsa ON public.sesi_login USING btree (kedaluwarsa_pada);


--
-- TOC entry 3446 (class 1259 OID 32905)
-- Name: setoran_nasabah_tanggal; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX setoran_nasabah_tanggal ON public.setoran USING btree (nasabah_id, tanggal_setoran DESC, id DESC);


--
-- TOC entry 3451 (class 1259 OID 32906)
-- Name: setoran_tanggal; Type: INDEX; Schema: public; Owner: neondb_owner
--

CREATE INDEX setoran_tanggal ON public.setoran USING btree (tanggal_setoran DESC, id DESC);


--
-- TOC entry 3659 (class 2618 OID 73856)
-- Name: v_mutasi_saldo _RETURN; Type: RULE; Schema: public; Owner: neondb_owner
--

CREATE OR REPLACE VIEW public.v_mutasi_saldo AS
 SELECT s.nasabah_id,
    s.id AS setoran_id,
    NULL::uuid AS ref,
    'setoran'::text AS jenis,
    sum(d.subtotal_rp) AS nominal,
    s.dicatat_pada AS dibuat
   FROM (public.setoran s
     JOIN public.detail_setoran d ON ((d.setoran_id = s.id)))
  WHERE (s.metode_penerimaan = 'tabungan'::text)
  GROUP BY s.id
UNION ALL
 SELECT p.nasabah_id,
    NULL::bigint AS setoran_id,
    p.ref,
    m.jenis,
        CASE
            WHEN (m.jenis = 'debit'::text) THEN (- p.nominal)
            ELSE p.nominal
        END AS nominal,
    m.dibuat
   FROM (public.mutasi_penarikan m
     JOIN public.penarikan_saldo p ON ((p.ref = m.ref)));


--
-- TOC entry 3656 (class 2618 OID 32871)
-- Name: v_riwayat_setoran _RETURN; Type: RULE; Schema: public; Owner: neondb_owner
--

CREATE OR REPLACE VIEW public.v_riwayat_setoran AS
 SELECT s.id AS setoran_id,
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
    'Terverifikasi'::text AS status,
    s.metode_penerimaan
   FROM ((((public.setoran s
     JOIN public.akun n ON ((n.id = s.nasabah_id)))
     JOIN public.akun p ON ((p.id = s.pengelola_id)))
     JOIN public.detail_setoran d ON ((d.setoran_id = s.id)))
     JOIN public.jenis_sampah j ON ((j.id = d.jenis_sampah_id)))
  GROUP BY s.id, n.id, p.id;


--
-- TOC entry 3658 (class 2618 OID 32880)
-- Name: v_saldo_nasabah _RETURN; Type: RULE; Schema: public; Owner: neondb_owner
--

CREATE OR REPLACE VIEW public.v_saldo_nasabah AS
 SELECT n.id AS nasabah_id,
    n.kode_akun AS kode_nasabah,
    n.nama,
    (b.buku - h.cadangan) AS saldo_rp,
    w.total_kg,
    w.kg_tahun_ini,
    b.buku AS saldo_buku_rp,
    h.cadangan AS dicadangkan_rp
   FROM (((public.akun n
     CROSS JOIN LATERAL ( SELECT COALESCE(sum(v_mutasi_saldo.nominal), (0)::numeric) AS buku
           FROM public.v_mutasi_saldo
          WHERE (v_mutasi_saldo.nasabah_id = n.id)) b)
     CROSS JOIN LATERAL ( SELECT COALESCE(sum(penarikan_saldo.nominal), (0)::numeric) AS cadangan
           FROM public.penarikan_saldo
          WHERE ((penarikan_saldo.nasabah_id = n.id) AND (((penarikan_saldo.sumber = 'manual'::text) AND (penarikan_saldo.status = 'pending'::text)) OR ((penarikan_saldo.sumber = 'xendit_test'::text) AND (penarikan_saldo.status = ANY (ARRAY['pending'::text, 'unknown'::text, 'processing'::text, 'pending_compliance'::text])))))) h)
     CROSS JOIN LATERAL ( SELECT COALESCE(sum(v_riwayat_setoran.berat_kg), (0)::numeric) AS total_kg,
            COALESCE(sum(v_riwayat_setoran.berat_kg) FILTER (WHERE (EXTRACT(year FROM v_riwayat_setoran.tanggal_setoran) = EXTRACT(year FROM (now() AT TIME ZONE 'Asia/Jakarta'::text)))), (0)::numeric) AS kg_tahun_ini
           FROM public.v_riwayat_setoran
          WHERE (v_riwayat_setoran.nasabah_id = n.id)) w)
  WHERE (n.peran = 'nasabah'::text);


--
-- TOC entry 3506 (class 2620 OID 73761)
-- Name: harga_sampah histori_harga; Type: TRIGGER; Schema: public; Owner: neondb_owner
--

CREATE TRIGGER histori_harga AFTER INSERT OR UPDATE OF harga_per_kg ON public.harga_sampah FOR EACH ROW EXECUTE FUNCTION public.simpan_perubahan_harga();


--
-- TOC entry 3507 (class 2620 OID 73906)
-- Name: penarikan_saldo stop_dispatch; Type: TRIGGER; Schema: public; Owner: neondb_owner
--

CREATE TRIGGER stop_dispatch BEFORE INSERT OR UPDATE ON public.penarikan_saldo FOR EACH ROW EXECUTE FUNCTION public.stop_dispatch();


--
-- TOC entry 3485 (class 2606 OID 49154)
-- Name: akun akun_diperiksa_oleh_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.akun
    ADD CONSTRAINT akun_diperiksa_oleh_fkey FOREIGN KEY (diperiksa_oleh) REFERENCES public.akun(id);


--
-- TOC entry 3486 (class 2606 OID 32909)
-- Name: detail_setoran detail_setoran_jenis_sampah_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.detail_setoran
    ADD CONSTRAINT detail_setoran_jenis_sampah_id_fkey FOREIGN KEY (jenis_sampah_id) REFERENCES public.jenis_sampah(id);


--
-- TOC entry 3487 (class 2606 OID 32914)
-- Name: detail_setoran detail_setoran_setoran_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.detail_setoran
    ADD CONSTRAINT detail_setoran_setoran_id_fkey FOREIGN KEY (setoran_id) REFERENCES public.setoran(id);


--
-- TOC entry 3488 (class 2606 OID 32919)
-- Name: harga_sampah harga_sampah_jenis_sampah_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.harga_sampah
    ADD CONSTRAINT harga_sampah_jenis_sampah_id_fkey FOREIGN KEY (jenis_sampah_id) REFERENCES public.jenis_sampah(id);


--
-- TOC entry 3489 (class 2606 OID 32924)
-- Name: jadwal_layanan jadwal_layanan_layanan_kode_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.jadwal_layanan
    ADD CONSTRAINT jadwal_layanan_layanan_kode_fkey FOREIGN KEY (layanan_kode) REFERENCES public.layanan(kode);


--
-- TOC entry 3490 (class 2606 OID 32929)
-- Name: jadwal_layanan jadwal_layanan_pengelola_id_peran_pengelola_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.jadwal_layanan
    ADD CONSTRAINT jadwal_layanan_pengelola_id_peran_pengelola_fkey FOREIGN KEY (pengelola_id, peran_pengelola) REFERENCES public.akun(id, peran);


--
-- TOC entry 3501 (class 2606 OID 73818)
-- Name: mutasi_penarikan mutasi_penarikan_ref_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.mutasi_penarikan
    ADD CONSTRAINT mutasi_penarikan_ref_fkey FOREIGN KEY (ref) REFERENCES public.penarikan_saldo(ref);


--
-- TOC entry 3503 (class 2606 OID 73848)
-- Name: payout_event payout_event_ref_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.payout_event
    ADD CONSTRAINT payout_event_ref_fkey FOREIGN KEY (ref) REFERENCES public.penarikan_saldo(ref);


--
-- TOC entry 3502 (class 2606 OID 73831)
-- Name: payout_rate payout_rate_nasabah_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.payout_rate
    ADD CONSTRAINT payout_rate_nasabah_id_fkey FOREIGN KEY (nasabah_id) REFERENCES public.akun(id);


--
-- TOC entry 3504 (class 2606 OID 73899)
-- Name: penarikan_audit penarikan_audit_aktor_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_audit
    ADD CONSTRAINT penarikan_audit_aktor_fkey FOREIGN KEY (aktor) REFERENCES public.akun(id);


--
-- TOC entry 3505 (class 2606 OID 73894)
-- Name: penarikan_audit penarikan_audit_ref_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_audit
    ADD CONSTRAINT penarikan_audit_ref_fkey FOREIGN KEY (ref) REFERENCES public.penarikan_saldo(ref);


--
-- TOC entry 3499 (class 2606 OID 73799)
-- Name: penarikan_saldo penarikan_saldo_nasabah_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_saldo
    ADD CONSTRAINT penarikan_saldo_nasabah_id_fkey FOREIGN KEY (nasabah_id) REFERENCES public.akun(id);


--
-- TOC entry 3500 (class 2606 OID 73876)
-- Name: penarikan_saldo penarikan_saldo_petugas_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.penarikan_saldo
    ADD CONSTRAINT penarikan_saldo_petugas_fkey FOREIGN KEY (petugas) REFERENCES public.akun(id);


--
-- TOC entry 3494 (class 2606 OID 32969)
-- Name: pengajuan_penjemputan pengajuan_penjemputan_jadwal_layanan_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.pengajuan_penjemputan
    ADD CONSTRAINT pengajuan_penjemputan_jadwal_layanan_id_fkey FOREIGN KEY (jadwal_layanan_id) REFERENCES public.jadwal_layanan(id);


--
-- TOC entry 3495 (class 2606 OID 32974)
-- Name: pengajuan_penjemputan pengajuan_penjemputan_nasabah_id_peran_nasabah_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.pengajuan_penjemputan
    ADD CONSTRAINT pengajuan_penjemputan_nasabah_id_peran_nasabah_fkey FOREIGN KEY (nasabah_id, peran_nasabah) REFERENCES public.akun(id, peran);


--
-- TOC entry 3496 (class 2606 OID 32979)
-- Name: pengajuan_penjemputan pengajuan_penjemputan_pengelola_id_peran_pengelola_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.pengajuan_penjemputan
    ADD CONSTRAINT pengajuan_penjemputan_pengelola_id_peran_pengelola_fkey FOREIGN KEY (pengelola_id, peran_pengelola) REFERENCES public.akun(id, peran);


--
-- TOC entry 3498 (class 2606 OID 73755)
-- Name: riwayat_perubahan_harga riwayat_perubahan_harga_jenis_sampah_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.riwayat_perubahan_harga
    ADD CONSTRAINT riwayat_perubahan_harga_jenis_sampah_id_fkey FOREIGN KEY (jenis_sampah_id) REFERENCES public.jenis_sampah(id);


--
-- TOC entry 3497 (class 2606 OID 41490)
-- Name: sesi_login sesi_login_akun_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.sesi_login
    ADD CONSTRAINT sesi_login_akun_id_fkey FOREIGN KEY (akun_id) REFERENCES public.akun(id) ON DELETE CASCADE;


--
-- TOC entry 3491 (class 2606 OID 32934)
-- Name: setoran setoran_nasabah_id_peran_nasabah_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.setoran
    ADD CONSTRAINT setoran_nasabah_id_peran_nasabah_fkey FOREIGN KEY (nasabah_id, peran_nasabah) REFERENCES public.akun(id, peran);


--
-- TOC entry 3492 (class 2606 OID 32988)
-- Name: setoran setoran_pengajuan_nasabah_fk; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.setoran
    ADD CONSTRAINT setoran_pengajuan_nasabah_fk FOREIGN KEY (pengajuan_penjemputan_id, nasabah_id) REFERENCES public.pengajuan_penjemputan(id, nasabah_id);


--
-- TOC entry 3493 (class 2606 OID 32939)
-- Name: setoran setoran_pengelola_id_peran_pengelola_fkey; Type: FK CONSTRAINT; Schema: public; Owner: neondb_owner
--

ALTER TABLE ONLY public.setoran
    ADD CONSTRAINT setoran_pengelola_id_peran_pengelola_fkey FOREIGN KEY (pengelola_id, peran_pengelola) REFERENCES public.akun(id, peran);


-- Completed on 2026-12-15 12:23:58

--
-- PostgreSQL database dump complete
--

\unrestrict UirXBxz7hxL9QN73L5MXPk8Aj2GopNa84KgPqzxavucn11dZeDcCKeIAONhjE1Z

