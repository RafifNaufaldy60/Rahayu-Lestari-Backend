import { timingSafeEqual } from 'node:crypto';
import { ensure } from '../utils/errors.js';
import * as v from '../utils/validation.js';
import { digest } from '../utils/security.js';
import { unseal } from './xendit.js';

export const publicColumns='ref,nominal,channel,akhir,status,failure_code,dibuat,diperbarui,sumber,metode,alasan';
export async function checkTestDatabase(db,config) {
  if (!config) return false;
  const row=(await db.query("SELECT current_database()='bank_sampah_payout_test' AND current_setting('bank_sampah.test_business',true)=$1 AS ok",[config.business])).rows[0];
  return row?.ok===true;
}

const states={ACCEPTED:'processing',ROUTING:'processing',REQUESTED:'processing',READY:'processing',LOCKED:'processing',
  PENDING_COMPLIANCE_ASSESSMENT:'pending_compliance',FAILED:'failed',REJECTED:'failed',CANCELLED:'failed',EXPIRED:'failed',SUCCEEDED:'succeeded',REVERSED:'reversed'};
export async function recordStatus(db,config,data,business) {
  ensure(data && typeof data.reference_id==='string' && /^po-[a-zA-Z0-9-]{1,80}$/.test(data.payout_id) &&
    business===config.business && (!data.business_id || data.business_id===business),422,'EVENT_TIDAK_VALID','Identitas payout tidak sesuai.');
  const ref=v.uuid(data.reference_id);
  await db.transaction(async client=>{
    const row=(await client.query("SELECT * FROM penarikan_saldo WHERE ref=$1 AND sumber='xendit_test' FOR UPDATE",[ref])).rows[0];
    ensure(row && row.business_id===business && (!row.payout_id || row.payout_id===data.payout_id),422,'REFERENSI_TIDAK_VALID','Referensi payout tidak cocok.');
    const account=unseal(config.key,row.tujuan).recipient.account_details, received=data.recipient?.account_details;
    ensure(data.source_currency==='IDR' && data.destination_currency==='IDR' && data.source_amount===Number(row.nominal) &&
      data.destination_amount===Number(row.nominal) && received && Object.keys(account).every(k=>account[k]===received[k]),
      422,'PAYOUT_TIDAK_COCOK','Nominal atau tujuan payout tidak cocok.');
    const next=states[data.status] || 'unknown';
    await client.query('INSERT INTO payout_event(ref,payout_id,status) VALUES($1,$2,$3) ON CONFLICT DO NOTHING',[ref,data.payout_id,data.status]);
    const updated=Number.isFinite(Date.parse(data.updated)) ? new Date(data.updated) : null;
    const final=['succeeded','failed','reversed'].includes(next);
    if (['reversed','failed'].includes(row.status) || (row.status==='succeeded' && next!=='reversed') ||
        (!final && row.provider_updated && (!updated || updated<row.provider_updated))) return;
    if(['succeeded','reversed'].includes(next))
      await client.query("INSERT INTO mutasi_penarikan(ref,jenis) VALUES($1,'debit') ON CONFLICT DO NOTHING",[ref]);
    if(next==='reversed') await client.query("INSERT INTO mutasi_penarikan(ref,jenis) VALUES($1,'reversal') ON CONFLICT DO NOTHING",[ref]);
    const failure=typeof data.failure_code==='string' && /^[A-Z_]{1,60}$/.test(data.failure_code) ? data.failure_code : null;
    await client.query(`UPDATE penarikan_saldo SET status=$2,payout_id=$3,failure_code=$4,provider_updated=greatest(provider_updated,$5::timestamptz),diperbarui=now(),
      berikutnya=now()+CASE WHEN $2='succeeded' THEN interval '1 day' ELSE interval '1 minute' END WHERE ref=$1`,[ref,next,data.payout_id,failure,updated]);
  });
}

export function validCallback(config,token) {
  return Boolean(config && token && timingSafeEqual(Buffer.from(digest(token)),Buffer.from(digest(config.token))));
}

