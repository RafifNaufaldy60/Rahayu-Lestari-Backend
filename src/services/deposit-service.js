import * as v from '../utils/validation.js';
import { ensure } from '../utils/errors.js';
import { todayJakarta } from '../utils/dates.js';
import { digest } from '../utils/security.js';

// Public receipt fields shared by the customer list and detail.
// Before migration 004 every deposit was credited to savings. JSON key lookup
// also works on that older view, where a direct column reference fails.
export const customerHistoryColumns = `r.setoran_id,r.kode_setoran,r.tanggal_setoran,r.dicatat_pada,
  r.nasabah_id,r.kode_nasabah,r.nama_nasabah,r.jenis_sampah,r.berat_kg,r.nilai_setoran_rp,r.status,
  COALESCE(to_jsonb(r)->>'metode_penerimaan','tabungan') AS metode_penerimaan`;

export async function transactionDetail(client, id, ownerId = null) {
  const row = (await client.query(`SELECT ${ownerId === null ? 'r.*,s.pengajuan_penjemputan_id' : customerHistoryColumns} FROM v_riwayat_setoran r
    JOIN setoran s ON s.id=r.setoran_id WHERE r.setoran_id=$1 AND ($2::bigint IS NULL OR r.nasabah_id=$2)`, [id, ownerId])).rows[0];
  ensure(row, 404, 'TIDAK_DITEMUKAN', 'Transaksi tidak ditemukan.');
  const rincian = (await client.query(`SELECT d.jenis_sampah_id,j.nama AS jenis_sampah,j.kategori,
    d.berat_kg,d.harga_per_kg::text,d.subtotal_rp FROM detail_setoran d
    JOIN jenis_sampah j ON j.id=d.jenis_sampah_id WHERE d.setoran_id=$1 ORDER BY d.jenis_sampah_id`, [id])).rows;
  return { ...row, rincian };
}

function fingerprint(value) {
  return digest(JSON.stringify({
    ...(value.harga_dikonfirmasi ? {harga_dikonfirmasi:value.harga_dikonfirmasi} : {}),
    ...(value.metode_penerimaan === 'tunai' ? { metode_penerimaan: 'tunai' } : {}),
    pengelola_id: String(value.pengelola_id), nasabah_id: String(value.nasabah_id), tanggal_setoran: value.tanggal_setoran,
    pengajuan_penjemputan_id: value.pengajuan_penjemputan_id == null ? null : String(value.pengajuan_penjemputan_id),
    rincian: value.rincian.map(item => ({ jenis_sampah_id: String(item.jenis_sampah_id), berat_kg: v.weight(item.berat_kg) }))
      .sort((a, b) => Number(a.jenis_sampah_id) - Number(b.jenis_sampah_id)),
  }));
}

export async function saveDeposit(db, body, key, actor, {legacy = false} = {}) {
  v.fields(body, ['nasabah_id', 'tanggal_setoran', 'pengajuan_penjemputan_id', 'rincian','metode_penerimaan','tunai_dibayar']);
  const oldRequest = legacy && body.metode_penerimaan === undefined;
  const metode = v.choice(oldRequest ? 'tabungan' : body.metode_penerimaan, ['tunai','tabungan'], 'metode_penerimaan');
  ensure(metode !== 'tunai' || body.tunai_dibayar === true, 400,'TUNAI_BELUM_DIBAYAR','Konfirmasikan pembayaran tunai.');
  const value = {
    metode_penerimaan: metode,
    pengelola_id: actor.id,
    nasabah_id: v.id(body.nasabah_id, 'nasabah_id'),
    tanggal_setoran: v.date(body.tanggal_setoran, 'tanggal_setoran'),
    pengajuan_penjemputan_id: body.pengajuan_penjemputan_id == null ? null : v.id(body.pengajuan_penjemputan_id, 'pengajuan_penjemputan_id'),
  };
  ensure(value.tanggal_setoran <= todayJakarta(), 400, 'VALIDASI_GAGAL', 'Tanggal setoran tidak boleh di masa depan.');
  ensure(Array.isArray(body.rincian) && body.rincian.length >= 1 && body.rincian.length <= 100,
    400, 'VALIDASI_GAGAL', 'rincian harus berisi 1–100 jenis sampah.');
  value.rincian = body.rincian.map(item => {
    v.fields(item, ['jenis_sampah_id', 'berat_kg','harga_dikonfirmasi']);
    return { jenis_sampah_id: v.id(item.jenis_sampah_id, 'jenis_sampah_id', 2147483647n), berat_kg: v.weight(item.berat_kg) };
  });
  ensure(new Set(value.rincian.map(item => item.jenis_sampah_id)).size === value.rincian.length,
    400, 'VALIDASI_GAGAL', 'Gabungkan berat untuk jenis sampah yang sama menjadi satu rincian.');
  const requestKey = v.uuid(key);
  if (!oldRequest) {
    value.harga_dikonfirmasi=body.rincian.map(item=>{
      const price=String(item.harga_dikonfirmasi);
      ensure(/^\d{1,10}$/.test(price),400,'VALIDASI_GAGAL','Harga yang dikonfirmasi diperlukan.');
      return [String(item.jenis_sampah_id),price];
    }).sort(([a],[b])=>Number(a)-Number(b));
  }
  const payloadHash = fingerprint(value);
  return db.transaction(async client => {
    // Retry bersamaan menunggu lock yang sama hingga COMMIT/ROLLBACK.
    await client.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [requestKey]);
    const existing = (await client.query('SELECT id,payload_hash FROM setoran WHERE kunci_permintaan=$1', [requestKey])).rows[0];
    if (existing) {
      const data = await transactionDetail(client, existing.id);
      ensure((existing.payload_hash || fingerprint(data)) === payloadHash, 409, 'KUNCI_BERBEDA_ISI', 'Idempotency-Key sudah digunakan untuk permintaan berbeda.');
      return { data, replayed: true };
    }
    if (value.pengajuan_penjemputan_id) {
      const pickup = (await client.query('SELECT * FROM pengajuan_penjemputan WHERE id=$1 FOR UPDATE', [value.pengajuan_penjemputan_id])).rows[0];
      ensure(pickup && pickup.nasabah_id === value.nasabah_id, 422, 'PENGAJUAN_TIDAK_VALID', 'Pengajuan harus milik nasabah yang dipilih.');
      ensure(pickup.status === 'disetujui', 409, 'STATUS_PENGAJUAN_TIDAK_VALID', 'Setoran penjemputan memerlukan pengajuan berstatus disetujui dan belum selesai.');
      const schedule = (await client.query('SELECT * FROM jadwal_layanan WHERE id=$1 FOR SHARE', [pickup.jadwal_layanan_id])).rows[0];
      ensure(schedule && schedule.tersedia && schedule.layanan_kode === 'penjemputan' && schedule.tanggal === value.tanggal_setoran,
        422, 'JADWAL_TIDAK_VALID', 'Tanggal setoran penjemputan harus sesuai jadwal penjemputan yang disetujui dan tersedia.');
    }
    // Fungsi existing mengambil tarif historis dan menghitung subtotal NUMERIC.
    const { rows } = await client.query('SELECT catat_setoran($1::bigint,$2::bigint,$3::date,$4::uuid,$5::jsonb) AS id',
      [actor.id, value.nasabah_id, value.tanggal_setoran, requestKey, JSON.stringify(value.rincian)]);
    const id = rows[0].id;
    await client.query('UPDATE setoran SET payload_hash=$1,pengajuan_penjemputan_id=$2,metode_penerimaan=$4 WHERE id=$3', [payloadHash, value.pengajuan_penjemputan_id, id, metode]);
    const actual = await client.query('SELECT d.jenis_sampah_id,d.harga_per_kg,j.tampil FROM detail_setoran d JOIN jenis_sampah j ON j.id=d.jenis_sampah_id WHERE setoran_id=$1',[id]);
    for (const item of body.rincian) {
      const row = actual.rows.find(r => String(r.jenis_sampah_id) === String(item.jenis_sampah_id));
      ensure(row?.tampil && (oldRequest || String(row.harga_per_kg) === String(item.harga_dikonfirmasi)),409,'HARGA_BERUBAH','Periksa harga terbaru dan konfirmasikan kembali setoran.');
    }
    if (value.pengajuan_penjemputan_id) await client.query("UPDATE pengajuan_penjemputan SET status='selesai' WHERE id=$1", [value.pengajuan_penjemputan_id]);
    return { data: await transactionDetail(client, id), replayed: false };
  });
}
