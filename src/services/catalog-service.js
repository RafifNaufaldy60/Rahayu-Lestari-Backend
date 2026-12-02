import * as v from '../utils/validation.js';
import { ensure } from '../utils/errors.js';
import { todayJakarta } from '../utils/dates.js';

export async function saveCatalogItem(db, id, input) {
  v.fields(input,['nama','kategori','panduan','harga_per_kg','tampil','revisi','foto']);
  let photo=null, mime=null;
  if(input.foto) {
    const match=typeof input.foto==='string' && /^data:(image\/(?:jpeg|png));base64,([A-Za-z0-9+/=]+)$/.exec(input.foto);
    ensure(match,400,'FOTO_INVALID','Gunakan foto PNG atau JPEG.');
    mime=match[1];photo=Buffer.from(match[2],'base64');
    ensure(photo.length<=5*1024*1024 && (mime==='image/png' ? photo.subarray(0,8).toString('hex')==='89504e470d0a1a0a' :
      photo.subarray(0,3).toString('hex')==='ffd8ff'),400,'FOTO_INVALID','Format atau ukuran foto tidak sesuai.');
  }
  const fields = [v.text(input.nama,'Nama',{max:120}),v.choice(input.kategori,['Plastik','Kertas','Logam','Kaca','Lainnya'],'kategori'),
    v.text(input.panduan,'Panduan',{max:1000}),v.boolean(input.tampil,'tampil')];
  const price = String(input.harga_per_kg)==='0' ? '0' : v.id(input.harga_per_kg,'Harga per kg',2147483647n);
  return db.transaction(async client => {
    let row;
    if (id) {
      row = (await client.query(`UPDATE jenis_sampah SET nama=$1,kategori=$2,panduan=$3,tampil=$4,revisi=revisi+1
        WHERE id=$5 AND revisi=$6 RETURNING id,revisi`,[...fields,id,v.id(input.revisi,'revisi')])).rows[0];
      ensure(row,409,'REVISI_BERUBAH','Item sudah berubah. Muat ulang daftar sebelum mengedit.');
    } else {
      row = (await client.query('INSERT INTO jenis_sampah(nama,kategori,panduan,tampil) VALUES($1,$2,$3,$4) RETURNING id,revisi',fields)).rows[0];
    }
    if(input.foto !== undefined) await client.query('UPDATE jenis_sampah SET foto=$1,foto_tipe=$2 WHERE id=$3',[photo,mime,row.id]);
    await client.query('UPDATE jenis_sampah SET diubah=now() WHERE id=$1',[row.id]);
    const date = todayJakarta();
    const previous = (await client.query('SELECT harga_per_kg FROM harga_sampah WHERE jenis_sampah_id=$1 AND berlaku_mulai <= $2 ORDER BY berlaku_mulai DESC LIMIT 1',[row.id,date])).rows[0];
    if (String(previous?.harga_per_kg) !== price) {
      await client.query(`INSERT INTO harga_sampah(jenis_sampah_id,berlaku_mulai,harga_per_kg) VALUES($1,$2,$3)
        ON CONFLICT(jenis_sampah_id,berlaku_mulai) DO UPDATE SET harga_per_kg=excluded.harga_per_kg`,[row.id,date,price]);
    }
    return row;
  });
}
