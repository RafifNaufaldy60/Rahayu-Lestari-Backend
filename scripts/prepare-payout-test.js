import {config} from '../src/config.js';
import {createDatabase} from '../src/db.js';
import {createTestBase} from '../test/helpers/base-schema.js';
import {migrate} from '../src/migrate.js';

const target=new URL(config.databaseUrl);
if(target.pathname!=='/bank_sampah_payout_test' || !(['localhost','127.0.0.1'].includes(target.hostname) ||
   (target.hostname.endsWith('.neon.tech') && target.hostname===process.env.PAYOUT_TEST_HOST))) {
  throw new Error('Pilih database bank_sampah_payout_test khusus pengujian.');
}
const db=createDatabase();
try {
  const check=await db.query(`SELECT current_database()='bank_sampah_payout_test' AND NOT EXISTS
    (SELECT FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','v','S','m','p')) AS kosong`);
  if(!check.rows[0].kosong)throw new Error('Diperlukan database uji kosong untuk persiapan awal.');
  await createTestBase(db,'public');
  await migrate(db);
  console.log('Schema uji dan katalog referensi siap. Buat akun sintetis untuk simulasi.');
} finally {await db.close()}
