import { submitManual } from '../services/manual-withdrawal.js';
import {ensure} from '../utils/errors.js';
import * as v from '../utils/validation.js';
import {checkTestDatabase,publicColumns,recordStatus,validCallback} from '../services/payout-service.js';

const events={'v3_payout.succeeded':'SUCCEEDED','v3_payout.failed':'FAILED','v3_payout.rejected':'REJECTED',
  'v3_payout.pending_compliance':'PENDING_COMPLIANCE_ASSESSMENT','v3_payout.reversed':'REVERSED'};

export function payoutController(db,config,verifyDatabase=checkTestDatabase) {
  return {
    channels:(req,res)=>res.json({data:['bank','wallet','tunai'],mode:'manual'}),
    create:async(req,res)=>res.status(201).json({data:await submitManual(db,req.user,req.body,req.get('Idempotency-Key'))}),
    list:async(req,res)=>{
      v.fields(req.query,['page','limit']);
      const {limit,offset}=v.pagination(req.query);
      const result=await db.query(`SELECT ${publicColumns} FROM penarikan_saldo WHERE nasabah_id=$1 ORDER BY dibuat DESC,ref LIMIT $2 OFFSET $3`,[req.user.id,limit+1,offset]);
      res.json({data:result.rows.slice(0,limit),more:result.rows.length>limit});
    },
    request:async(req,res)=>{
      const result=await db.query(`SELECT ${publicColumns} FROM penarikan_saldo WHERE kunci=$1 AND nasabah_id=$2`,[v.uuid(req.params.key),req.user.id]);
      res.json({data:result.rows[0] || null});
    },
    detail:async(req,res)=>{
      const result=await db.query(`SELECT ${publicColumns} FROM penarikan_saldo WHERE ref=$1 AND nasabah_id=$2`,[v.uuid(req.params.ref),req.user.id]);
      ensure(result.rows[0],404,'TIDAK_DITEMUKAN','Penarikan tidak ditemukan.');
      res.json({data:result.rows[0]});
    },
    webhook:async(req,res)=>{
      ensure(validCallback(config,req.get('x-callback-token')),403,'TOKEN_TIDAK_VALID','Token webhook tidak valid.');
      ensure(await verifyDatabase(db,config),503,'PAYOUT_NONAKTIF','Lingkungan uji tidak sesuai.');
      const {event,business_id,data}=req.body || {};
      ensure(Object.hasOwn(events,event) && data?.status===events[event],422,'EVENT_TIDAK_VALID','Event tidak sesuai status.');
      await recordStatus(db,config,data,business_id);
      res.sendStatus(200);
    }
  };
}
