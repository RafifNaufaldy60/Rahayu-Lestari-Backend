# Penarikan saldo manual

Nasabah mengajukan transfer bank, e-wallet, atau pengambilan tunai di **Saldo & Riwayat**. Pengelola biasa dan ketua memeriksa pengajuan pada **Verifikasi Penarikan**. Aplikasi mencatat pembayaran yang dilakukan petugas di luar aplikasi.

## Menyiapkan database uji

1. Hentikan semua backend dan worker versi lama yang menggunakan database tujuan. Periksa apakah ada transfer yang sudah dikirim sebelum proses berhenti. Simpan backup database berikut kunci historisnya.
2. Di PowerShell yang sudah memiliki `DATABASE_URL` untuk database uji, masuk ke folder backend. Blok ini berhenti bila nama database atau host berbeda dari target uji.

   ```powershell
   Set-Location 'D:\website\bank-sampah-final-projek\backend'
   & {
     $target = [uri]$env:DATABASE_URL
     if ($target.AbsolutePath -ne '/bank_sampah_payout_test' -or !$env:PAYOUT_TEST_HOST -or $target.Host -ne $env:PAYOUT_TEST_HOST) {
       throw 'Pilih kembali koneksi database uji di terminal ini.'
     }
     npm.cmd run db:migrate
     if ($LASTEXITCODE -eq 0) { npm.cmd run dev }
   }
   ```

3. Di terminal kedua jalankan `npm.cmd run dev` dari folder frontend. Gunakan URL lokal yang ditampilkan Vite dan origin yang telah diizinkan backend.
4. Masuk sebagai nasabah uji dengan saldo. Ajukan Rp10.000 dari Rp21.000. Sebelum pembayaran, saldo buku yang diharapkan Rp21.000, cadangan Rp10.000, dan saldo tersedia Rp11.000.
5. Dalam sesi browser terpisah, masuk sebagai pengelola. Buka pengajuan, periksa identitas dan tujuan, lalu setujui. Untuk transfer, ambil tugas. Untuk tunai, tandai siap diambil. Gunakan simulasi penyerahan saat menguji. Saat operasional, periksa bukti transfer atau identitas penerima tunai sebelum mencatat penyelesaian.
6. Isi catatan atau referensi pembayaran dan konfirmasi selesai. Saldo buku dan tersedia sekarang Rp11.000, dengan cadangan Rp0. Untuk menguji penolakan, buat pengajuan baru dan masukkan alasan pada tahap verifikasi. Saldo tersedia kembali setelah penolakan.

Jika koneksi terputus setelah pembayaran, petugas yang mengambil tugas membuka kembali referensi yang sama, mencocokkan bukti pembayaran lalu melanjutkan konfirmasi. Penugasan bertahan saat sesi berakhir.

## Transisi dari Xendit

Versi sebelumnya mencadangkan saldo lalu menjadwalkan pengiriman atau pemeriksaan melalui worker. Versi manual menghapus startup worker, pembuatan payout dan retry pengiriman. Webhook serta `scripts/reconcile-payout.js` masih mencocokkan status historis melalui identitas bisnis, tujuan, nominal dan referensi. Rekonsiliasi menggunakan GET ke penyedia dan dapat memperbarui ledger lokal. Pertahankan kredensial Test Mode lama selama masih ada transaksi historis yang memerlukannya. Periksa transaksi dengan status belum pasti sebelum melepaskan cadangan atau membayar siapa pun.

Pada inspeksi hanya-baca, database yang dikonfigurasi di workspace belum memiliki tabel `penarikan_saldo`. Status transaksi database lain, termasuk sesi PowerShell pengguna, harus diperiksa pada database tujuan. Bila tabel sudah ada, jalankan `SELECT status, count(*) FROM penarikan_saldo GROUP BY status` sebelum migrasi.

## Implementasi

- `backend/migrations/005_manual_withdrawals.sql` menandai data lama sebagai `xendit_test`, menambahkan sumber, metode, saldo saat pengajuan, petugas, alasan, audit status, serta kunci enkripsi tujuan manual. Backup database harus mencakup tabel kunci. Migrasi memeriksa saldo sebelum dan sesudah penggantian view. Trigger memblokir pembuatan payout otomatis baru dan peningkatan jumlah percobaan pengiriman.
- `backend/src/services/manual-withdrawal.js` memeriksa akun aktif dan saldo tersedia, mengunci akun saat reservasi, dan memeriksa kunci idempotensi. Persetujuan mempertahankan cadangan. Penolakan melepas cadangan. Penyelesaian menulis satu debit dan mengubah status dalam transaksi yang sama. Petugas yang mengambil tugas memegang hak konfirmasi.
- `backend/index.js`, `src/services/xendit.js`, `src/services/payout-service.js`, `src/controllers/payout-controller.js`, serta `src/routes/api.js` menangani pemisahan pengajuan manual dan rekonsiliasi lama.
- `frontend/src/components/Withdrawal.jsx` dan `pages/BalancePage.jsx` menampilkan formulir, ringkasan konfirmasi, bukti pengajuan, cadangan, dan riwayat. `router/index.jsx`, `components/pengelola/navigation.js`, `pages/pengelola/VerifikasiPenarikanPage.jsx`, dan `styles/verifikasi.css` menambahkan menu, antrean, filter, pencarian dan dialog. Wrapper tabel menerima fokus dan menggulir kolom hingga tombol aksi. Filter dan pagination berada di luar wrapper.
- Pengujian fitur berada pada `backend/test/payout.test.js` dan pemeriksaan navigasi pada `frontend/src/test/pengelola.test.jsx`. Alur manual tidak membutuhkan dependency atau environment variable baru.

## API

| Metode | Endpoint di bawah /api | Fungsi |
| --- | --- | --- |
| GET | /penarikan/channel | Metode manual |
| POST | /penarikan | Pengajuan dengan header Idempotency-Key melalui sesi nasabah aktif |
| GET | /penarikan | Riwayat milik nasabah |
| GET | /penarikan/permintaan/:key atau /penarikan/:ref | Pemulihan permintaan atau detail |
| GET | /pengelola/penarikan | Antrean, statistik, pencarian, filter metode/status dan pagination |
| GET | /pengelola/penarikan/:ref | Detail dan audit |
| PATCH | /pengelola/penarikan/:ref/:action | setujui, tolak, proses, siap-diambil, selesai |
| POST | /webhooks/xendit/payout | Rekonsiliasi transaksi Xendit historis |

## Hasil pengujian

63 tes backend lulus pada PostgreSQL lokal terisolasi. Skenario mencakup pengajuan bersamaan, reservasi, klaim petugas, penolakan, pembayaran bank/e-wallet/tunai, konfirmasi ganda dan callback historis. 139 tes frontend lulus. Build dan lint frontend berhasil dengan peringatan.

Edge headless menggunakan respons API sintetis untuk membuka dialog nasabah dan pengelola pada lebar 320, 390, 768, 1024, 1366, 1440 dan 1920 piksel. Pengukuran menunjukkan isi dialog dan halaman muat secara horizontal, serta wrapper tabel dapat digeser ketika kolom melampaui area konten. Uji tersebut mengukur layout. Transaksi PostgreSQL diuji secara terpisah. Migrasi database aktif dan pembayaran riil berada di luar pengujian ini.
