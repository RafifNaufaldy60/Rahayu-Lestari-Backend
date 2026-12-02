# Setoran, katalog harga, dan penarikan saldo uji

Bagian Xendit di bawah mendokumentasikan versi historis. Untuk pengajuan baru dan langkah pengujian saat ini, gunakan [panduan penarikan manual](PENARIKAN-MANUAL.md).

## Menjalankan aplikasi

Gunakan Node sesuai `backend/package.json` dan dua terminal. Untuk mencoba fitur setoran dan katalog, biarkan `PAYOUT_ENABLED=false`. Keduanya menggunakan PostgreSQL secara langsung. Gunakan akun dan setoran sintetis dalam database uji.

1. Siapkan database PostgreSQL kosong bernama `bank_sampah_payout_test` pada localhost atau branch Neon pengujian. Pada Neon, isi `PAYOUT_TEST_HOST` dengan hostname persis dari branch tersebut. Gunakan database kosong terpisah dari data nasabah. Periksa nama database dan host sebelum menjalankan perintah.
2. Dari folder `backend`, gunakan `.env.example` sebagai referensi. Arahkan `DATABASE_URL` ke database uji. Pada instalasi baru jalankan `npm ci`. Jalankan `node scripts/prepare-payout-test.js` satu kali untuk membangun skema dasar dari snapshot proyek, mengisi referensi katalog dan menerapkan migrasi. Script memeriksa nama database dan bahwa skema tujuan kosong.
3. Pada database uji yang sudah memiliki skema dasar proyek, gunakan `npm run db:migrate`. Runner memeriksa checksum dan membungkus migrasi dalam transaksi. Migrasi 004 membandingkan saldo **setiap nasabah** sebelum dan sesudah perubahan. Jika pemeriksaan gagal, periksa penyebabnya sebelum mengulang. Untuk database aktif, siapkan backup yang telah diuji pemulihannya dan minta persetujuan terpisah sebelum migrasi.
4. Jalankan `npm run dev` dari `backend`. Dari `frontend`, jalankan `npm ci` pada instalasi baru lalu `npm run dev`. URL bawaan frontend adalah `http://localhost:5173`, backend `http://localhost:3000/api`.
5. Buat nasabah sintetis melalui registrasi. Untuk pengelola uji gunakan alur registrasi dan persetujuan ketua yang sudah ada. Lihat [panduan persetujuan](./PERSETUJUAN-PENGELOLA.md). Di **Kelola Info Harga**, buat jenis, isi panduan, harga dan visibilitas. Di **Catat Setoran**, pilih nasabah, timbang, periksa harga, pilih hasil setoran lalu simpan. Penarikan membutuhkan saldo dari setoran digital.

## Konfigurasi Xendit

Buat akun melalui pendaftaran Dashboard Xendit dengan email bisnis dan selesaikan verifikasi yang diminta. Masuk ke **Test Mode**, pastikan bisnis yang dipilih benar, lalu buka pengaturan developer untuk membuat **Development Secret API Key** dengan permission **MONEY-OUT** yang diperlukan Create/Get Payout. Catat business ID dari akun tersebut. Pada Webhook Settings, ambil verification token Test Mode. Masukkan semua rahasia langsung ke environment backend. [Dashboard Xendit](https://dashboard.xendit.co/) · [API keys](https://docs.xendit.co/docs/api-keys) · [Create Payout v3](https://docs.xendit.co/apidocs/create-payout-v3)

| Variabel backend | Nilai dan fungsi |
|---|---|
| `PAYOUT_PROVIDER`, `PAYOUT_MODE` | `xendit`, `test` |
| `PAYOUT_ENABLED` | Bawaan `false`. Ubah ke `true` hanya pada instalasi uji yang telah dikonfigurasi. |
| `DATABASE_URL`, `PAYOUT_TEST_HOST` | URL database uji. Host khusus wajib untuk Neon. Backend memeriksa nama database aktual dan penanda bisnis sebelum menerima penarikan. |
| `XENDIT_SECRET_KEY`, `XENDIT_WEBHOOK_TOKEN`, `XENDIT_BUSINESS_ID` | Development key, token webhook dan bisnis pemilik akun uji. |
| `PAYOUT_DATA_KEY` | Kunci acak 32 byte dalam 64 karakter heksadesimal. Buat dengan pengelola rahasia atau generator kriptografis. Simpan cadangannya. Worker membutuhkan kunci yang sama untuk mendekripsi tujuan pada pekerjaan lama. |
| `PAYOUT_CHANNELS` | Array JSON kosong secara bawaan. Setiap entri memerlukan `label`, `type` (`SWIFT` atau `WALLET`), `code` (routing value v3), `min`, `max`, `digitsMin`, `digitsMax`. Gunakan batas rupiah bulat dan jumlah digit yang dikonfirmasi untuk akun serta channel tersebut. |
| `PAYOUT_DAILY_COUNT` | Jumlah pengajuan per akun dalam 24 jam, bawaan 3. Berlaku juga pembatasan percobaan per akun dan per IP dalam 15 menit. |
| `PAYOUT_CONFIRMED_REPLAY_MINUTES` | Bawaan 0. Aktifkan replay otomatis hanya jika Xendit mengonfirmasi jaminan retensi idempotency untuk integrasi akun. Gunakan jendela yang lebih pendek dari retensi, maksimal 60 menit. |

Sebagai pemilik **database pengujian**, jalankan perintah berikut setelah mengganti placeholder dengan business ID uji. Restart backend agar pool menggunakan pengaturan database baru.

```sql
ALTER DATABASE bank_sampah_payout_test
  SET bank_sampah.test_business = '<BUSINESS_ID_UJI>';
```

Konfirmasikan akses **Payout v3 domestik IDR** serta routing value dengan Xendit sebelum mengisi allowlist. Figma menampilkan DANA, OVO, GoPay, transfer bank dan ambil tunai. Dukungan channel spesifik akun belum diverifikasi. Ambil tunai di loket tidak memiliki proses payout otomatis. Nama tujuan harus sesuai nama profil nasabah. Validasi format lokal dan pencocokan nama profil belum membuktikan kepemilikan rekening. Bila tersedia pada akun, Account Verification merupakan integrasi terpisah. [Cakupan Indonesia](https://docs.xendit.co/docs/payout-coverage-indonesia) · [Account Verification](https://docs.xendit.co/docs/account-verification-enumerations)

## Webhook dan simulasi

1. Siapkan endpoint HTTPS publik untuk **POST /api/webhooks/xendit/payout**. Untuk backend lokal, tunnel dapat diarahkan ke reverse proxy yang hanya meneruskan method dan path tersebut. Simpan header `x-callback-token` saat meneruskan request. Pembukaan tunnel dan konfigurasi Dashboard memerlukan persetujuan pemilik. [Set up webhooks](https://docs.xendit.co/docs/payouts-set-up-webhooks)
2. Di **Dashboard → Webhook Settings → PAYOUT** pada Test Mode, daftarkan URL untuk event `v3_payout.succeeded`, `.failed`, `.reversed`, `.rejected`, dan `.pending_compliance`. Gunakan **Test and Save**. Jika Dashboard mengirim contoh generik, log pengiriman dapat membuktikan keterjangkauan endpoint. Backend hanya mengakui event bisnis dengan referensi, tujuan, mata uang dan nominal yang cocok dengan pekerjaan lokal. [Payout webhook](https://docs.xendit.co/apidocs/payout-v3-webhook) · [Webhook authentication](https://docs.xendit.co/docs/handling-webhooks/)
3. Masuk sebagai nasabah uji, pilih **Saldo & Riwayat → Tarik saldo**. Pilih channel yang dikonfirmasi, isi tujuan, nominal dan kata sandi pada langkah konfirmasi. Biaya nasabah dalam kebijakan uji adalah Rp0. Cadangan langsung terlihat. Tujuan baru menunggu 15 menit sebelum worker dapat mengirimkannya. Dana pada akun Xendit dan saldo hak tabungan PostgreSQL dikelola terpisah.
4. Untuk skenario berhasil, gunakan detail uji yang diterima channel. Untuk kegagalan, Xendit mendokumentasikan nomor simulasi seperti `121212` untuk `INVALID_DESTINATION`. Beberapa nomor simulasi lebih pendek daripada format channel Indonesia. Gunakan skenario yang cocok atau uji kontrak v3 langsung dari lingkungan backend Test Mode sesuai panduan Xendit. Pertahankan validasi channel di aplikasi. Cocokkan reference ID, payout ID, status dan waktu dengan transaksi di Dashboard mode uji. Periksa log webhook dan saldo setelah notifikasi. [Skenario resmi](https://docs.xendit.co/docs/test-scenarios-payouts)

## Rekonsiliasi dan pemulihan

Worker mengambil pekerjaan menggunakan `FOR UPDATE SKIP LOCKED`, menyimpan waktu percobaan, lalu melepas transaksi PostgreSQL sebelum melakukan HTTP Basic ke `https://api.xendit.co/v3/payouts`. Header versi adalah `2025-09-01`. UUID referensi lokal juga menjadi idempotency key Xendit. Key milik browser memiliki constraint unik per nasabah. [Kontrak idempotency](https://docs.xendit.co/apidocs/create-payout-v3)

API menerima laporan status dari response create, webhook terautentikasi atau GET by ID. Dalam satu transaksi, backend mengunci baris penarikan, memeriksa identitas dan menyimpan event beserta mutasinya. Status nonfinal menahan cadangan. `SUCCEEDED` menghasilkan satu debit. Kegagalan definitif melepaskan cadangan. `REVERSED` mempertahankan debit serta mencatat satu kredit pengembalian. Jika reversal tiba lebih dahulu, keduanya dicatat secara atomik. [Siklus status](https://docs.xendit.co/docs/payout-status-lifecycle)

Jika worker kehilangan response create sebelum payout ID tersimpan, cadangan bertahan dalam status `unknown`. Webhook sah dapat menghubungkan payout ID melalui referensi lokal. Jika ada payout ID, worker memeriksa status per menit dan memeriksa kembali transaksi berhasil per hari untuk reversal. Bila webhook belum tiba dan replay belum diizinkan, cari reference ID di Dashboard Test Mode, kemudian gunakan ID yang telah dicocokkan.

```powershell
node scripts/reconcile-payout.js <REFERENCE_UUID> <PAYOUT_ID>
```

Perintah tersebut membaca status melalui GET by ID dan memvalidasi kembali seluruh identitas transaksi. Untuk investigasi gunakan query baca-saja di bawah. Jika Xendit belum dapat memastikan apakah pembayaran dibuat, simpan cadangan dan eskalasikan reference ID kepada Xendit. Pengembalian manual atau pengiriman baru berisiko menggandakan pembayaran. [Get Payout by ID](https://docs.xendit.co/apidocs/get-payout-v3-by-id)

```sql
SELECT ref, status, payout_id, percobaan, failure_code, dibuat, berikutnya
FROM penarikan_saldo
WHERE status IN ('pending','unknown','processing','pending_compliance')
ORDER BY dibuat;
```

## Menjalankan pemeriksaan

Dari `backend`, isi `TEST_DATABASE_URL` untuk PostgreSQL terpisah dari `DATABASE_URL`. Helper membuat dan membersihkan skema uji privat. Jalankan `npm run check` dan `node --test test/*.test.js`. Untuk koleksi HTTP lama, ikuti [panduan Postman](./POSTMAN.md). Dari `frontend`, jalankan `npm run lint`, `npm test -- --maxWorkers=2`, dan `npm run build`. Tes payout memakai adapter simulasi yang hanya berada di berkas tes. Pembuktian integrasi Xendit membutuhkan Development API Key, akses channel dan webhook HTTPS uji yang dapat dijangkau.
