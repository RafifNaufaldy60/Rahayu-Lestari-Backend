import { randomUUID, createHmac } from 'node:crypto';
import * as v from '../utils/validation.js';
import { ensure } from '../utils/errors.js';
import { seal,unseal } from './xendit.js';
import { publicColumns } from './payout-service.js';

const providers=['DANA','OVO','GoPay'];
export const methods=['bank','wallet','tunai'];
export const statuses=['pending','approved','processing','ready_for_pickup','completed','rejected'];
async function dataKey(client) {
  return (await client.query('SELECT secret FROM manual_destination_key')).rows[0].secret;
}

export async function submitManual(db,user,body,header) {
  v.fields(body,['metode','channel','nomor','nama','nominal']);
  const key=v.uuid(header), amount=v.id(body.nominal,'Nominal');
  const method=v.choice(body.metode,methods,'Metode');
  const cash=method==='tunai';
  const channel=cash?'Loket bank sampah':method==='wallet'?v.choice(body.channel,providers,'E-wallet'):v.text(body.channel,'Nama bank',{max:80});
  const number=cash?'':v.text(body.nomor,'Nomor tujuan',{max:24});
  ensure(cash || (method==='wallet'?/^08\d{7,12}$/:/^\d{6,24}$/).test(number),400,'TUJUAN_INVALID','Periksa format nomor tujuan.');
  const name=cash?user.nama:v.text(body.nama,'Nama pemilik',{max:100});
  const attempts=(await db.query(`INSERT INTO payout_rate(nasabah_id,mulai,jumlah) VALUES($1,now(),1)
    ON CONFLICT(nasabah_id) DO UPDATE SET jumlah=CASE WHEN payout_rate.mulai<now()-interval '15 minutes' THEN 1 ELSE payout_rate.jumlah+1 END,
    mulai=CASE WHEN payout_rate.mulai<now()-interval '15 minutes' THEN now() ELSE payout_rate.mulai END RETURNING jumlah`,[user.id])).rows[0];
  ensure(attempts.jumlah<=5,429,'BATAS_PERCOBAAN','Tunggu 15 menit sebelum mencoba kembali.');
  return db.transaction(async client=>{
    const actor=(await client.query("SELECT id FROM akun WHERE id=$1 AND aktif AND peran='nasabah' AND status_akun='active' AND (login_locked_until IS NULL OR login_locked_until<=now()) FOR UPDATE",[user.id])).rows[0];
    ensure(actor,403,'AKSES_DITOLAK','Akun nasabah tidak dapat mengajukan penarikan.');
    const secret=await dataKey(client);
    const fingerprint=createHmac('sha256',secret).update(JSON.stringify([method,amount,channel,name,number])).digest('hex');
    const previous=(await client.query(`SELECT ${publicColumns},payload_hash FROM penarikan_saldo WHERE nasabah_id=$1 AND kunci=$2`,[user.id,key])).rows[0];
    if(previous){
      const {payload_hash,...receipt}=previous;
      ensure(payload_hash===fingerprint,409,'KUNCI_BERBEDA','Isi permintaan ulang berbeda.');
      return receipt;
    }
    const balance=(await client.query('SELECT saldo_rp FROM v_saldo_nasabah WHERE nasabah_id=$1',[user.id])).rows[0].saldo_rp;
    ensure(BigInt(balance)>=BigInt(amount),422,'SALDO_KURANG','Saldo tersedia tidak mencukupi.');
    const ref=randomUUID();
    const receipt=(await client.query(`INSERT INTO penarikan_saldo(ref,nasabah_id,kunci,payload_hash,nominal,channel,tujuan,akhir,tujuan_hash,sumber,metode,saldo_awal,berikutnya)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8,'','manual',$9,$10,'infinity') RETURNING ${publicColumns}`,
      [ref,user.id,key,fingerprint,amount,channel,seal(secret,{name,number}),number.slice(-4),method,balance])).rows[0];
    await client.query("INSERT INTO penarikan_audit(ref,status,aktor) VALUES($1,'pending',$2)",[ref,user.id]);
    return receipt;
  });
}

const summaryFields='p.ref,p.status,p.nominal,p.metode,p.channel,p.akhir,p.dibuat,p.saldo_awal,p.petugas,p.alasan,a.nama,a.kode_akun';
const source=" FROM penarikan_saldo p JOIN akun a ON a.id=p.nasabah_id WHERE p.sumber='manual'";
export function manualManagement(db){
  return {
    list:async(req,res)=>{
      v.fields(req.query,['search','metode','status','page','limit']);
      const {limit,page,offset}=v.pagination(req.query);
      const params=[v.search(req.query.search),req.query.metode?v.choice(req.query.metode,methods,'Metode'):null,req.query.status?v.choice(req.query.status,statuses,'Status'):null];
      const where=source+' AND ($1::text IS NULL OR a.nama ILIKE $1 OR a.kode_akun ILIKE $1 OR p.ref::text ILIKE $1) AND ($2::text IS NULL OR metode=$2) AND ($3::text IS NULL OR p.status=$3)';
      res.json(await db.transaction(async client=>{
        const count=(await client.query('SELECT count(*)'+where,params)).rows[0].count;
        const rows=(await client.query('SELECT '+summaryFields+where+' ORDER BY p.dibuat DESC,p.ref LIMIT $4 OFFSET $5',[...params,limit,offset])).rows;
        const stats=(await client.query(`SELECT count(*) FILTER(WHERE status='pending') pending,coalesce(sum(nominal) FILTER(WHERE status='pending'),0) nominal,
          count(*) FILTER(WHERE status='completed' AND diperbarui::date=current_date) selesai,count(*) FILTER(WHERE status='ready_for_pickup') siap FROM penarikan_saldo WHERE sumber='manual'`)).rows[0];
        return {data:rows,meta:v.pageMeta(count,page,limit),stats};
      },{readOnly:true,repeatableRead:true}));
    },
    detail:async(req,res)=>{
      const ref=v.uuid(req.params.ref);
      res.json(await db.transaction(async client=>{
        const row=(await client.query('SELECT '+summaryFields+',p.tujuan'+source+' AND p.ref=$1',[ref])).rows[0];
        ensure(row,404,'TIDAK_DITEMUKAN','Pengajuan tidak ditemukan.');
        const {tujuan,...data}=row;
        const destination=unseal(await dataKey(client),tujuan);
        const audit=(await client.query('SELECT h.status,h.catatan,h.waktu,a.nama FROM penarikan_audit h JOIN akun a ON a.id=h.aktor WHERE ref=$1 ORDER BY waktu',[ref])).rows;
        return {data:{...data,pemilik:destination.name,nomor:String(data.petugas)===String(req.user.id)?destination.number:null,audit}};
      },{readOnly:true,repeatableRead:true}));
    },
    action:async(req,res)=>{
      const ref=v.uuid(req.params.ref);
      const action=v.choice(req.params.action,['setujui','tolak','proses','siap-diambil','selesai'],'Aksi');
      v.fields(req.body,['catatan','dibayar']);
      const note=v.text(req.body.catatan,'Catatan',{optional:!['tolak','selesai'].includes(action),max:500});
      const result=await db.transaction(async client=>{
        const migration=await client.query("SELECT 1 FROM schema_migrations WHERE nama='006_debit_on_approval.sql'");
        ensure(migration.rowCount===1,503,'MIGRASI_DIPERLUKAN','Migrasi saldo penarikan perlu diterapkan sebelum verifikasi.');
        const p=(await client.query("SELECT * FROM penarikan_saldo WHERE sumber='manual' AND ref=$1 FOR UPDATE",[ref])).rows[0];
        ensure(p,404,'TIDAK_DITEMUKAN','Pengajuan tidak ditemukan.');
        const actor=req.user.id;
        const transitions={setujui:['pending','approved'],tolak:['pending','rejected'],proses:['approved','processing'],'siap-diambil':['approved','ready_for_pickup'],selesai:[p.metode==='tunai'?'ready_for_pickup':'processing','completed']};
        const [from,next]=transitions[action];
        if(action==='selesai'){
          ensure(String(p.petugas)===String(actor) && req.body.dibayar===true,409,'CLAIM_INVALID','Hanya petugas yang menangani dapat mengonfirmasi pembayaran.');
          if(p.status==='completed')return {status:p.status};
        }
        ensure(p.status===from && (action!=='proses'||p.metode!=='tunai') && (action!=='siap-diambil'||p.metode==='tunai'),409,'STATUS_INVALID','Status telah berubah atau tindakan tidak sesuai metode.');
        if(p.status==='pending'){
          const bal=(await client.query('SELECT saldo_rp,dicadangkan_rp FROM v_saldo_nasabah WHERE nasabah_id=$1',[p.nasabah_id])).rows[0];
          ensure(BigInt(bal.saldo_rp)>=0n && BigInt(bal.dicadangkan_rp)>=BigInt(p.nominal),409,'CADANGAN_INVALID','Periksa saldo yang dicadangkan.');
          if(next==='approved')await client.query("INSERT INTO mutasi_penarikan(ref,jenis) VALUES($1,'debit')",[ref]);
        }
        await client.query(`UPDATE penarikan_saldo SET status=$2,diperbarui=now(),petugas=CASE WHEN $2 IN ('processing','ready_for_pickup') THEN $3 ELSE petugas END,
          alasan=CASE WHEN $2='rejected' THEN $4 ELSE alasan END WHERE ref=$1`,[ref,next,actor,note]);
        await client.query('INSERT INTO penarikan_audit(ref,status,aktor,catatan) VALUES($1,$2,$3,$4)',[ref,next,actor,note]);
        return {status:next};
      });
      res.json({data:result});
    }
  };
}
