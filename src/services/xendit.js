import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';

export function payoutConfig(env = process.env) {
  try {
    const db = new URL(env.DATABASE_URL);
    const testHost=['localhost','127.0.0.1'].includes(db.hostname) || (db.hostname===env.PAYOUT_TEST_HOST && db.hostname.endsWith('.neon.tech'));
    if ([...db.searchParams.keys()].some(key=>!['sslmode','channel_binding'].includes(key)) ||
        env.PAYOUT_ENABLED !== 'true' || env.PAYOUT_PROVIDER !== 'xendit' || env.PAYOUT_MODE !== 'test' ||
        env.NODE_ENV === 'production' || !testHost ||
        db.pathname !== '/bank_sampah_payout_test' || !/^xnd_development_.+/.test(env.XENDIT_SECRET_KEY || '') ||
        !env.XENDIT_WEBHOOK_TOKEN || !env.XENDIT_BUSINESS_ID || !/^[a-f0-9]{64}$/i.test(env.PAYOUT_DATA_KEY || '')) return null;
    return {business:env.XENDIT_BUSINESS_ID,token:env.XENDIT_WEBHOOK_TOKEN,
      key:Buffer.from(env.PAYOUT_DATA_KEY,'hex'),secret:env.XENDIT_SECRET_KEY};
  } catch { return null; }
}

export function seal(key, body) {
  const iv=randomBytes(12), cipher=createCipheriv('aes-256-gcm',key,iv);
  const data=Buffer.concat([cipher.update(JSON.stringify(body),'utf8'),cipher.final()]);
  return Buffer.concat([iv,cipher.getAuthTag(),data]).toString('base64');
}
export function unseal(key, text) {
  const data=Buffer.from(text,'base64'), cipher=createDecipheriv('aes-256-gcm',key,data.subarray(0,12));
  cipher.setAuthTag(data.subarray(12,28));
  return JSON.parse(Buffer.concat([cipher.update(data.subarray(28)),cipher.final()]).toString());
}

export function xenditProvider(config) {
  async function request(path,init) {
    const response=await fetch('https://api.xendit.co/v3/payouts'+path,{...init,redirect:'error',signal:AbortSignal.timeout(12000),
      headers:{Authorization:'Basic '+Buffer.from(config.secret+':').toString('base64'),'api-version':'2025-09-01','Content-Type':'application/json',...init.headers}});
    if (!response.ok) throw new Error('Xendit HTTP '+response.status);
    return response.json();
  }
  return {get:id=>request('/'+encodeURIComponent(id),{method:'GET'})};
}
