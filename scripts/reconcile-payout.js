import '../src/config.js';
import {createDatabase} from '../src/db.js';
import {payoutConfig,xenditProvider} from '../src/services/xendit.js';
import {recordStatus,checkTestDatabase} from '../src/services/payout-service.js';
import {uuid} from '../src/utils/validation.js';

const config=payoutConfig();
if(!config)throw new Error('Konfigurasi Test Mode belum lengkap.');
const [reference,id]=process.argv.slice(2);
uuid(reference);
if(!/^po-[a-zA-Z0-9-]{1,80}$/.test(id))throw new Error('Payout ID tidak valid.');
const db=createDatabase();
try {
  if(!await checkTestDatabase(db,config))throw new Error('Database uji tidak cocok.');
  const result=await xenditProvider(config).get(id);
  if(result.reference_id!==reference)throw new Error('Referensi berbeda.');
  await recordStatus(db,config,result,result.business_id);
  console.log('Rekonsiliasi selesai.');
} finally {await db.close()}
