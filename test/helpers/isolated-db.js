import pg from 'pg';
import { randomBytes } from 'node:crypto';
import { createTestBase } from './base-schema.js';
import { createDatabase, connectionString } from '../../src/db.js';
import { config } from '../../src/config.js';
import { migrate } from '../../src/migrate.js';

// Menyalin DEFINISI dari inspeksi, bukan data akun/transaksi, bukan LIKE INCLUDING DEFAULTS
// (yang bisa menyimpan referensi sequence public). Tidak ada fallback search_path ke public.
export async function isolatedDatabase({ beforeMigration } = {}) {
  const url = process.env.TEST_DATABASE_URL;
  if (!url) throw new Error('TEST_DATABASE_URL wajib: tidak ada fallback ke DATABASE_URL.');
  const target = new URL(connectionString(url));
  const production = config.databaseUrl ? new URL(connectionString(config.databaseUrl)) : null;
  const host = value => value.hostname.replace('-pooler.', '.');
  if (production && host(target) === host(production) && target.port === production.port && target.pathname === production.pathname) {
    throw new Error('Database pengujian harus terpisah dari DATABASE_URL proyek.');
  }
  const admin = new pg.Client({ connectionString: connectionString(url), connectionTimeoutMillis: 15000 });
  const schema = `bs_test_${Date.now()}_${randomBytes(6).toString('hex')}`;
  let created = false;
  let db;
  const cleanup = async () => {
    if (db) await db.close();
    if (created && /^bs_test_\d+_[a-f0-9]{12}$/.test(schema)) {
      await admin.query(`DROP SCHEMA "${schema}" CASCADE`);
      created = false;
    }
    await admin.end();
  };
  try {
    await admin.connect();
    await admin.query(`CREATE SCHEMA "${schema}"`);
    created = true;
    db = createDatabase({ url, schema });
    await createTestBase(db,schema);
    if (beforeMigration) await beforeMigration(db);
    await migrate(db);
    const crossReferences = (await db.query(`SELECT count(*) FROM pg_constraint c JOIN pg_class referenced ON referenced.oid=c.confrelid
      WHERE c.connamespace=$1::regnamespace AND referenced.relnamespace <> $1::regnamespace`, [schema])).rows[0].count;
    if (crossReferences !== '0') throw new Error('Fixture memiliki foreign key di luar schema uji.');
    return { db, cleanup, schema };
  } catch (error) { await cleanup(); throw error; }
}
