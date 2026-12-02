# Laporan setoran, katalog harga dan saldo

Alur Xendit dalam laporan ini telah digantikan oleh [penarikan saldo manual](PENARIKAN-MANUAL.md).

## Kondisi awal dan hasil

Proyek menggunakan React/Vite, Redux Toolkit, React Router, Axios, Express dan satu pool PostgreSQL. Pemeriksaan baca-saja pada Neon menemukan definisi keempat view dasar sesuai snapshot proyek. Saat diperiksa, basis data tersebut belum memiliki tabel penarikan maupun kolom metode setoran. Nilai setoran berasal dari tarif efektif pada tanggal penimbangan. Seluruh setoran sebelumnya diperhitungkan sebagai tabungan.

Ketua dan pengelola aktif dapat mencatat transaksi tunai atau digital serta mengelola katalog harga. Setoran tunai memerlukan konfirmasi penyerahan uang. Kedua metode mencatat seluruh berat dan nilai. Setoran digital menjadi kredit melalui view mutasi. API setoran lama tetap menerima payload historis dengan perilaku tabungan. Form baru menggunakan endpoint yang mewajibkan metode dan harga yang dikonfirmasi.

Katalog mendukung pencarian, filter kategori, panduan, foto JPG/PNG maksimum 5 MB, harga per kg, dan visibilitas. Revisi item mencegah edit bersamaan menimpa perubahan pengelola lain. Tarif efektif disimpan dengan primary key jenis/tanggal. Perubahan pada tanggal yang sama mempunyai audit nilai lama dan baru. Detail setoran menyimpan harga dan subtotal pada saat transaksi. Bila tarif yang tersimpan berbeda dari konfirmasi form, transaksi di-rollback dan pengelola diminta memeriksa rincian baru.

Halaman saldo menyediakan pilihan metode, ringkasan tujuan dan biaya, autentikasi ulang, riwayat penarikan dan pemulihan permintaan browser berdasarkan UUID. Kartu menampilkan saldo tersedia. Saat terdapat cadangan, kartu juga menampilkan saldo buku dan dana yang sedang dicadangkan. Daftar penarikan aktif diperbarui berkala dan diperiksa kembali ketika jendela memperoleh fokus.

## Database dan privasi

Migrasi SQL ada pada `migrations/004_wallet_catalog.sql`. Setoran lama diberi metode tabungan untuk mempertahankan saldo. View `v_mutasi_saldo` menyatukan kredit setoran digital, debit payout dan kredit reversal. `v_saldo_nasabah.saldo_rp` merupakan saldo tersedia, yaitu saldo buku dikurangi total penarikan nonfinal. Semua perhitungan uang otoritatif menggunakan angka presisi PostgreSQL.

Baris penarikan juga menjadi pekerjaan persisten. Penguncian baris nasabah menserialkan reservasi. Claim worker mencatat waktu kirim pertama, jumlah percobaan dan waktu pemeriksaan berikutnya. Tujuan lengkap dienkripsi AES-256-GCM. API riwayat hanya mengembalikan empat digit terakhir. Constraint mutasi memastikan setiap debit dan reversal dapat dicatat sekali per referensi. Event valid disimpan dalam transaksi yang sama dengan perubahan status dan mutasi. Dokumentasi operasional memuat penanganan timeout serta rekonsiliasi menggunakan ID penyedia. [Panduan penarikan uji](./PENARIKAN-UJI.md)

## Endpoint aplikasi

Semua path berikut berada di bawah `/api`.

| Method dan path | Akses dan hasil |
|---|---|
| POST /setoran/v2 | Pengelola aktif, setoran baru dengan konfirmasi metode dan tarif |
| POST /setoran | Pengelola aktif, kompatibilitas klien setoran sebelumnya |
| GET /setoran, GET /setoran/:id | Riwayat dan detail sesuai kepemilikan atau peran |
| GET /setoran/export.xlsx | Ekspor pengelola dengan metode hasil setoran |
| GET /jenis-sampah, GET /jenis-sampah/:id/harga | Katalog publik dan tarif efektif yang ditampilkan |
| GET /jenis-sampah/:id/foto | Foto publik item yang ditampilkan |
| GET, POST /pengelola/katalog | Daftar seluruh item atau tambah item oleh pengelola aktif |
| PATCH /pengelola/katalog/:id | Edit metadata, foto, visibilitas atau harga dengan pengecekan revisi |
| POST /harga-sampah | Endpoint pengelola sebelumnya untuk harga per tanggal |
| GET /saldo | Saldo buku, dana dicadangkan, saldo tersedia dan berat milik nasabah terautentikasi |
| GET /penarikan/channel | Channel Test Mode yang diizinkan backend |
| POST /penarikan | Validasi ulang, buat reservasi dan antrekan secara atomik |
| GET /penarikan, GET /penarikan/:ref | Riwayat dengan pagination atau detail milik nasabah |
| GET /penarikan/permintaan/:key | Periksa hasil permintaan sebelumnya menurut key dan identitas sesi |
| POST /webhooks/xendit/payout | Callback dengan autentikasi penyedia dan validasi data transaksi |

## Peta berkas

Path backend berikut relatif terhadap `backend/`. Dependensi dan lockfile tetap memakai versi proyek.

| Berkas | Perubahan |
|---|---|
| migrations/004_wallet_catalog.sql | Migrasi baru, kontrol integritas, view saldo, ledger, audit tarif dan pekerjaan payout |
| src/services/deposit-service.js | Metode dan tarif terkonfirmasi, idempotency, pemeriksaan dalam transaksi |
| src/controllers/deposit-controller.js | Kontrak setoran baru dan tambahan kolom ekspor |
| src/services/catalog-service.js | Simpan item, foto dan tarif secara atomik |
| src/controllers/catalog-controller.js | Daftar, visibilitas, foto dan revisi katalog |
| src/services/xendit.js | Konfigurasi Test Mode, enkripsi dan transport REST v3 |
| src/services/payout-service.js | Reservasi, pencocokan konfirmasi, worker, status dan rekonsiliasi |
| src/controllers/payout-controller.js | Endpoint nasabah dan autentikasi webhook |
| src/routes/api.js | Rute dan pembatasan akses |
| src/app.js | Batas body khusus upload katalog setelah pemeriksaan akses |
| index.js | Siklus hidup worker bersama server, termasuk shutdown saat payout nonaktif |
| scripts/prepare-payout-test.js | Persiapan skema dasar dengan katalog referensi di database kosong khusus uji |
| scripts/reconcile-payout.js | Rekonsiliasi melalui GET by ID dan verifikasi referensi lokal |
| test/helpers/base-schema.js, test/helpers/isolated-db.js | Fixture berbasis snapshot, termasuk sinkronisasi sequence jenis sampah |
| test/payout.test.js, package.json | Tes PostgreSQL dengan adapter simulasi dan script pengujian |
| .env.example | Placeholder environment backend |
| docs/PENARIKAN-UJI.md, docs/LAPORAN-FITUR-SALDO.md | Panduan konfigurasi, pemulihan, pengujian dan laporan |

Path frontend berikut relatif terhadap `frontend/src/`.

| Berkas | Perubahan |
|---|---|
| pages/pengelola/CatatanSetoranPage.jsx, styles/catatan-setoran.css | Rincian jamak, pilihan hasil, konfirmasi tunai, ringkasan dan area scroll desktop |
| pages/pengelola/KelolaHargaPage.jsx, styles/catalog-editor.css | Daftar, filter, tambah/edit, foto dan modal responsif |
| pages/InfoHargaPage.jsx | Foto aktual untuk katalog nasabah dengan ilustrasi fallback |
| components/pengelola/navigation.js, router/index.jsx | Menu dan route aktif bagi seluruh pengelola |
| services/api.js | Invalidation cache katalog dan harga sesudah penyimpanan |
| pages/BalancePage.jsx, styles/balance.css | Saldo tersedia, tombol, riwayat dan metode setoran |
| components/Withdrawal.jsx | Dialog tujuan, konfirmasi, key per nasabah, polling dan riwayat |
| components/DepositReceipt.jsx | Metode penerimaan pada bukti setoran |
| test/pengelola.test.jsx, test/withdrawal.test.jsx | Harapan menu baru, mode nonaktif dan konfirmasi penarikan |
| assets/dashboard/deposit-wallet.svg, deposit-cash.svg | Ikon pilihan hasil setoran |
| assets/dashboard/withdraw-bank.svg, withdraw-wallet.svg, withdraw-cash.svg | Ikon pilihan tujuan |
| assets/dashboard/catalog-item.svg, catalog-active.svg, catalog-history.svg, catalog-upload.svg, catalog.svg, catalog-sample.png | Aset katalog dari frame Figma dan foto contoh |

`.gitignore` pada root mengecualikan file environment rahasia. `backend/.env` pernah tercatat di Git dan kini berada di luar indeks. Jika revisi yang memuat file tersebut pernah terunggah ke GitHub, anggap kredensial di dalamnya berpotensi terekspos dan lakukan rotasi sebelum penggunaan nyata.

## Verifikasi

| Pemeriksaan | Hasil |
|---|---|
| PostgreSQL | Migrasi diuji dalam skema terisolasi. Persiapan database uji kosong dan pemanggilan ulang runner migrasi berhasil. |
| Backend Node | 63 tes lulus, termasuk regresi autentikasi, otorisasi, saldo, tarif, setoran, timeout simulasi, penarikan bersamaan, callback berulang, kegagalan dan reversal. |
| Postman CLI | 90 request, 269 assertion, 0 kegagalan pada server dan schema uji. |
| Frontend Vitest | 141 tes lulus pada 11 berkas. |
| Lint dan build | Pemeriksaan sintaks backend dan build produksi Vite berhasil. Lint frontend melaporkan peringatan React. Vite melaporkan chunk utama di atas 500 kB. |
| Edge headless | Catat Setoran, modal katalog dan modal penarikan diuji dengan data antarmuka simulasi pada lebar 1920, 1440, 1024, 768, 390 dan 320 px. Tidak terukur overflow horizontal pada dokumen atau dialog. Pada 1920 dan 1440 px ringkasan dan sidebar tetap di tempat saat form digulir. |
| Desain | Konteks dan screenshot kelima frame Figma terbaca. Pengukuran responsivitas tersebut belum membuktikan kesamaan piksel atau interaksi keyboard virtual pada perangkat fisik. Sidebar katalog menggunakan ikon kotak lokal dari desain katalog. |
| Xendit | Kontrak yang diimplementasikan adalah Payout v3 dengan header versi 2025-09-01. Hasil finansial yang diuji berasal dari mock. Pembuatan payout pada akun Xendit dan pengiriman webhook HTTPS dari Xendit masih memerlukan akses eksternal. |

Aktivasi memerlukan channel dan limit akun terkonfirmasi, Development API Key, business ID, token webhook, kunci enkripsi, penanda database uji dan endpoint HTTPS. Biaya nasabah Rp0, batas frekuensi serta jeda tujuan baru merupakan kebijakan pengembangan. Deployment, migrasi Neon aktif, publikasi tunnel, dan pengaturan akun eksternal memerlukan keputusan pemilik.
