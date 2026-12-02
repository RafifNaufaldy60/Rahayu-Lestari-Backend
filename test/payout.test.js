import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID,randomBytes} from 'node:crypto';
import {isolatedDatabase} from './helpers/isolated-db.js';
import {once} from 'node:events';
import {createApp} from '../src/app.js';
import {digest} from '../src/utils/security.js';
import {hashPassword} from '../src/utils/security.js';
import {todayJakarta} from '../src/utils/dates.js';
import {saveDeposit} from '../src/services/deposit-service.js';
import {submitManual,manualManagement} from '../src/services/manual-withdrawal.js';
import {seal,payoutConfig} from '../src/services/xendit.js';
import {saveCatalogItem} from '../src/services/catalog-service.js';
import {payoutController} from '../src/controllers/payout-controller.js';

test('Test Mode incomplete and production credentials remain disabled',()=>{
  assert.equal(payoutConfig({}),null);
  assert.equal(payoutConfig({PAYOUT_ENABLED:'true',PAYOUT_MODE:'test',XENDIT_SECRET_KEY:'production'}),null);
});

test('PostgreSQL terisolasi: katalog, setoran, reservasi, verifikasi dan penyelesaian manual',async()=>{
  const {db,cleanup}=await isolatedDatabase();
  try {
    const password='Sandi-Uji-Terisolasi-123';
    const actors=(await db.query(`INSERT INTO akun(nama,email,password_hash,peran,aktif,status_akun,is_ketua) VALUES
      ('Uji Nasabah','n@example.test',$1,'nasabah',true,'active',false),
      ('Uji Ketua','k@example.test',$1,'pengelola',true,'active',true),
      ('Uji Pengelola','p@example.test',$1,'pengelola',true,'active',false) RETURNING id,nama`,[await hashPassword(password)])).rows;
    const [user,...managers]=actors;
    const server=createApp(db,{origins:[],sessionHours:24}).listen(0,'127.0.0.1');
    await once(server,'listening');
    try{
      for(const actor of actors){
        const token=randomBytes(32).toString('base64url');
        await db.query("INSERT INTO sesi_login(akun_id,token_hash,kedaluwarsa_pada) VALUES($1,$2,now()+interval '1 hour')",[actor.id,digest(token)]);
        const api=(path,options={})=>fetch('http://127.0.0.1:'+server.address().port+'/api'+path,{...options,headers:{'Content-Type':'application/json',Authorization:'Bearer '+token}});
        const manager=actor.id!==user.id;
        assert.equal((await api('/pengelola/katalog')).status,manager?200:403);
        assert.equal((await api('/pengelola/katalog',{method:'POST',body:'{}'})).status,manager?400:403);
        assert.equal((await api('/penarikan/channel')).status,manager?403:200);
        assert.equal((await api('/penarikan',{method:'POST',body:'{}'})).status,manager?403:400);
        if(!manager)assert.equal((await api('/penarikan/'+randomUUID())).status,404);
      }
    } finally {await new Promise(resolve=>server.close(resolve))}
    const config={key:randomBytes(32),business:'mock-business',token:randomUUID(),daily:10,
      channels:[{label:'Simulasi',type:'WALLET',code:'MOCK',min:100,max:10000,digitsMin:10,digitsMax:13}]};
    const catalog={nama:'Jenis uji baru',panduan:'Bersih',kategori:'Kertas',harga_per_kg:'2500',tampil:true};
    const item=await saveCatalogItem(db,null,catalog);
    const deposit={nasabah_id:user.id,tanggal_setoran:todayJakarta(),rincian:[{jenis_sampah_id:item.id,berat_kg:'2',harga_dikonfirmasi:'2500'}]};
    const balance=async()=> (await db.query('SELECT * FROM v_saldo_nasabah WHERE nasabah_id=$1',[user.id])).rows[0];
    for(const manager of managers){
      for(const metode_penerimaan of ['tunai','tabungan']){
        const body={...deposit,metode_penerimaan,tunai_dibayar:true},key=randomUUID();
        const saved=await saveDeposit(db,body,key,manager);
        assert.equal(saved.data.metode_penerimaan,metode_penerimaan);
        assert.equal((await saveDeposit(db,body,key,manager)).replayed,true);
      }
    }
    assert.equal((await balance()).saldo_rp,'10000');
    await saveCatalogItem(db,item.id,{...catalog,revisi:item.revisi,harga_per_kg:'3500'});
    await assert.rejects(saveCatalogItem(db,item.id,{...catalog,revisi:item.revisi}),{code:'REVISI_BERUBAH'});
    await assert.rejects(saveDeposit(db,{...deposit,metode_penerimaan:'tabungan'},randomUUID(),managers[0]),{code:'HARGA_BERUBAH'});
    assert.equal((await balance()).saldo_rp,'10000');
    const input={nominal:'8000',metode:'wallet',channel:'DANA',nomor:'08123456789',nama:user.nama};
    const key=randomUUID();
    const requests=await Promise.allSettled([key,key,randomUUID()].map(k=>submitManual(db,user,input,k)));
    assert.ok(requests.some(r=>r.status==='rejected' && r.reason.code==='SALDO_KURANG'));
    const {ref}=requests.find(r=>r.status==='fulfilled').value;
    assert.equal((await balance()).saldo_rp,'2000');
    const manage=manualManagement(db);
    const action=(action,user=managers[0],target=ref)=>manage.action({params:{ref:target,action},user,body:{catatan:'Uji manual',dibayar:true}},{json(){}});
    assert.equal((await balance()).saldo_buku_rp,'10000');
    await action('setujui');
    assert.equal((await balance()).saldo_buku_rp,'2000');
    assert.equal((await balance()).dicadangkan_rp,'0');
    await action('proses');
    await assert.rejects(action('selesai',managers[1]),{status:409});
    await Promise.all([action('selesai'),action('selesai')]);
    assert.equal((await balance()).saldo_buku_rp,'2000');
    assert.equal((await balance()).dicadangkan_rp,'0');
    const cash=await submitManual(db,user,{...input,metode:'tunai',nominal:1000},randomUUID());
    await action('tolak',managers[1],cash.ref);
    assert.equal((await balance()).saldo_rp,'2000');
    await db.query('DELETE FROM payout_rate WHERE nasabah_id=$1',[user.id]);
    for(const metode of ['bank','tunai']){
      const receipt=await submitManual(db,user,{...input,metode,channel:'Bank Uji',nominal:500},randomUUID());
      await action('setujui',managers[1],receipt.ref);
      await action(metode==='tunai'?'siap-diambil':'proses',managers[1],receipt.ref);
      await action('selesai',managers[1],receipt.ref);
    }
    assert.equal((await balance()).saldo_rp,'1000');
    const historical=randomUUID(), recipient={account_details:{account_number:'00000000'}};
    // Synthesize a pre-cutover row inside the disposable fixture only.
    await db.transaction(async c=>{
      await c.query('ALTER TABLE penarikan_saldo DISABLE TRIGGER stop_dispatch');
      await c.query(`INSERT INTO penarikan_saldo(ref,nasabah_id,kunci,business_id,payload_hash,nominal,channel,tujuan,akhir,tujuan_hash)
        VALUES($1,$2,$3,$4,'fixture',100,'MOCK',$5,'0000','fixture')`,[historical,user.id,randomUUID(),config.business,seal(config.key,{recipient})]);
      await c.query('ALTER TABLE penarikan_saldo ENABLE TRIGGER stop_dispatch');
    });
    const callback=payoutController(db,config,async()=>true).webhook;
    const send=(status,event,reference_id=historical,token=config.token)=>callback({get:()=>token,body:{business_id:config.business,event,data:{reference_id,payout_id:'po-fixture',recipient,status,source_currency:'IDR',destination_currency:'IDR',source_amount:100,destination_amount:100}}},{sendStatus(){}});
    await assert.rejects(send('SUCCEEDED','v3_payout.succeeded',historical,'invalid'),{status:403});
    await assert.rejects(send('SUCCEEDED','v3_payout.succeeded',ref),{status:422});
    await send('SUCCEEDED','v3_payout.succeeded');
    await send('SUCCEEDED','v3_payout.succeeded');
    assert.equal((await balance()).saldo_rp,'900');
    await send('REVERSED','v3_payout.reversed');
    assert.equal((await balance()).saldo_rp,'1000');
  }finally{await cleanup()}
});
