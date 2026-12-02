import {readFile} from 'node:fs/promises';

export async function createTestBase(db,schema) {
  if(!/^(public|bs_test_[a-z0-9_]+)$/.test(schema))throw new Error('Schema uji tidak valid.');
  const snapshot = JSON.parse(await readFile(new URL('../../docs/database-inspection.json', import.meta.url), 'utf8'));
  const tables = [...new Set(snapshot.table_columns.map(column => column.table_name))];
  const statements = [];
  for (const table of tables) {
    const columns = snapshot.table_columns.filter(column => column.table_name === table).map(column => {
      let sql = `"${column.column_name}" ${column.sql_type}`;
      if (column.identity) sql += ` GENERATED ${column.identity === 'a' ? 'ALWAYS' : 'BY DEFAULT'} AS IDENTITY`;
      else if (column.generated) sql += ` GENERATED ALWAYS AS (${column.expression}) STORED`;
      else if (column.expression) sql += ` DEFAULT ${column.expression}`;
      if (column.not_null) sql += ' NOT NULL';
      return sql;
    });
    statements.push(`CREATE TABLE "${table}" (${columns.join(',')})`);
  }
  const constraints = snapshot.constraints.filter(row => !row.definition.startsWith('NOT NULL'));
  constraints.sort((a, b) => Number(a.definition.startsWith('FOREIGN KEY')) - Number(b.definition.startsWith('FOREIGN KEY')));
  for (const row of constraints) statements.push(`ALTER TABLE "${row.table_name}" ADD CONSTRAINT "${row.name}" ${row.definition}`);
  const constraintNames = new Set(constraints.map(row => row.name));
  for (const row of snapshot.indexes) if (!constraintNames.has(row.indexname)) statements.push(row.indexdef.replaceAll('public.', `"${schema}".`));
  for (const row of snapshot.functions) statements.push(row.definition.replaceAll('public.', `"${schema}".`).replace("TO 'public', 'pg_temp'", `TO '${schema}', 'pg_temp'`));
  for (const name of ['v_harga_terkini', 'v_riwayat_setoran', 'v_saldo_nasabah', 'v_ringkasan_pengelola']) {
    const view = snapshot.views.find(row => row.viewname === name);
    statements.push(`CREATE VIEW "${name}" AS ${view.definition}`);
  }
  const sql = statements.join(';\n');
  if (schema !== 'public' && /\bpublic[.']/.test(sql)) throw new Error('Fixture tidak boleh merujuk schema public.');
  await db.transaction(async client => {
    await client.query(sql);
    for (const row of snapshot.jenis_sampah) await client.query('INSERT INTO jenis_sampah(id,nama,kategori,panduan) OVERRIDING SYSTEM VALUE VALUES($1,$2,$3,$4)', [row.id, row.nama, row.kategori, row.panduan]);
    await client.query("SELECT setval(pg_get_serial_sequence('jenis_sampah','id'),(SELECT max(id) FROM jenis_sampah))");
    for (const row of snapshot.layanan) await client.query('INSERT INTO layanan(kode,nama,lokasi_atau_area,hari_rutin,syarat) VALUES($1,$2,$3,$4,$5)', [row.kode, row.nama, row.lokasi_atau_area, row.hari_rutin, row.syarat]);
    for (const row of snapshot.harga_sampah) await client.query("INSERT INTO harga_sampah VALUES($1,'2020-01-01',$2)", [row.jenis_sampah_id, row.harga_per_kg]);
  });
}
