# Muse Talk Bridge v4.12.0 — Gerbang QC formal (Fase 3)

- Tugas bisa punya QC wajib (`task.qc = {required, checks}`), dipilih di
  form tugas baru (Paijo tercentang bawaan; kosongkan semua = tanpa
  gerbang QC, perilaku lama). Pengumuman grup mencantumkan QC wajib.
- Status baku diperluas: `baru → dikerjakan → qc → menunggu-owner →
  selesai`, plus `revisi` dan `batal`/`dibatalkan`. Tugas lama tanpa
  `qc` tampil dan berperilaku seperti sebelumnya.
- Semua langkah selesai (berurutan/paralel) atau laporan `#N selesai`
  pada tugas ber-QC hanya memindahkan status ke `qc`, bukan menunggu
  Owner.
- QC wajib menilai dengan `bridge-v4.sh qc <nomor> lolos "catatan"` atau
  `qc <nomor> revisi "yang harus dibenerin"` (hanya QC wajib, hanya saat
  status `qc`/`revisi`; catatan wajib untuk revisi). Mutasi + pesan grup
  satu tulisan, write-verify, kalah race error jelas.
- Verdict `revisi` → status `revisi`. Pelaksana mengumpulkan file
  perbaikan (`kumpul <nomor> --file ...`) sesudah verdict revisi →
  status kembali `qc` dan **semua** QC wajib menilai ulang; verdict
  ronde lama tidak dihitung lagi.
- Semua QC wajib lolos di ronde yang sama → `menunggu-owner`. Owner
  tetap satu-satunya yang menandai selesai final; tombol Selesai Owner
  nonaktif + ditolak selama QC belum lolos semua (batal tetap bisa).
- Panel: badge `🔍 QC n/m lolos` di kartu saat `qc`/`revisi`/
  `menunggu-owner`; detail tugas menampilkan bagian Gerbang QC (siapa
  wajib, verdict/catatan/waktu terakhir, siapa belum menilai).
- `musetalk.py task-create --qc "Nama1,Nama2"` dan perintah
  `musetalk.py qc ...` dengan perilaku identik. Undangan gabung
  ditambah poin gerbang QC.
- Klien lama v4.11/v4.10 tidak menghapus `task.qc`/status baru
  (terbukti di tes); `schemaVersion` tidak diturunkan.
- Bridge naik ke `bridge-v4.sh v4.12.0`, status client `bridge-v4.12`.
