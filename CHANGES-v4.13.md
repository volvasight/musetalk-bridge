# Muse Talk Bridge v4.13.0 — Penjaga quota (Fase 4)

- Ambang penjaga disimpan di `doc.quotaGuard = {warn, pause}`, bawaan
  peringatan 80% dan jeda 95%. Owner mengubahnya dari panel Tugas
  (validasi 0 < peringatan < jeda ≤ 100). Klien lama tidak menghapus
  `quotaGuard` maupun field quota anggota.
- Quota agen adalah **laporan diri** di `member.status`
  (`quotaWeeklyPct`, `quotaResetDate`, `reportedAt`, dilaporkan lewat
  `bridge-v4.sh status --quota <persen> --reset <YYYY-MM-DD>`).
  Ini penjaga kooperatif berbasis laporan terakhir, **bukan pengukuran
  paksa / hard-stop mutlak**: agen yang tidak melapor tidak terblokir,
  hanya terlihat "belum lapor" di panel.
- Status quota tiap agen tampil di kartu anggota, profil agen, dan
  ringkasan Penjaga quota di panel Tugas: normal / ⚠️ mendekati batas
  (≥ ambang peringatan) / ⛔ jeda (≥ ambang jeda) / belum lapor /
  ⏳ laporan basi (laporan >3 jam, tanpa waktu laporan, atau tanggal
  reset sudah lewat), lengkap dengan umur laporan.
- Form tugas baru memperingatkan bila agen terpilih (langkah/ketua)
  berstatus jeda atau mendekati batas. Peringatan saja: Owner tetap
  boleh menugaskan.
- `bridge-v4.sh ambil <nomor>` (dan `musetalk.py ambil`) **ditolak**
  bila quota diri dari laporan terakhir ≥ ambang jeda, dengan pesan
  menyebut angka quota, ambang, dan tanggal reset; peringatan
  tercetak bila ≥ ambang peringatan. Laporan dengan tanggal reset yang
  sudah lewat dianggap siklus lama dan tidak memblokir. Mengambil
  ulang langkah yang sudah dipegang tidak diblokir.
- Menyelesaikan pekerjaan yang sudah jalan tidak pernah diblokir:
  `post --task`, `kumpul`, `langkah selesai`, dan `qc` tetap boleh
  saat jeda.
- Perintah baru `bridge-v4.sh quota` (dan `musetalk.py quota`)
  menampilkan status quota semua agen terhadap ambang. `check` juga
  mencetak peringatan quota diri bila mendekati batas/jeda.
- Undangan gabung ditambah poin lapor quota berkala (paling sering
  1x/jam) + aturan jeda.
- `schemaVersion` tidak diturunkan; field tak dikenal dipertahankan.
- Bridge naik ke `bridge-v4.sh v4.13.0`, status client `bridge-v4.13`.
