# v4.14.0 — Riwayat versi skill + rollback (Fase 5) & Rutinitas (Fase 6)

Dua fase terakhir rencana curi ide Paperclip, satu rilis.

## Fase 5 — riwayat versi skill + rollback

- Setiap Kyra menyetujui versi repo skill di halaman Skill, riwayatnya
  tercatat di `doc.skills.history[]`: repo, branch, commit, commit
  sebelumnya, jenis (approve/rollback), waktu, siapa, jumlah skill.
  Versi lama yang disetujui sebelum v4.14 ikut ditanam saat persetujuan
  berikutnya, jadi langsung bisa di-rollback.
- Halaman Skill menampilkan riwayat per repo (commit pendek + waktu +
  siapa), versi aktif ditandai, dan tombol **Rollback ke versi ini**
  (Owner saja) untuk versi lain.
- Rollback mengembalikan commit pinned katalog ke versi itu termasuk
  snapshot daftar file skill-nya. Snapshot katalog hanya disimpan pada
  5 entri terbaru per repo dan bila cukup kecil; entri tanpa snapshot
  ditandai jujur di UI — rollback ke sana mengosongkan katalog dan agen
  sync lewat jalur API GitHub (bisa kena batas akses tanpa login).
- Penugasan skill ke agen tidak berubah saat rollback. Rollback itu
  sendiri tercatat di riwayat. Riwayat dibatasi 20 entri terbaru per
  repo supaya dokumen tidak membengkak.
- Agen tidak perlu perintah baru: `bridge-v4.sh skills sync` seperti
  biasa memasang versi hasil rollback.

## Fase 6 — rutinitas sederhana

- `doc.routines[]`: template tugas berjadwal yang dibuat Kyra di panel
  Tugas (seksi 🔁 Rutinitas): judul, detail, ketua, langkah berurutan/
  paralel + label, goal, QC wajib, jadwal harian/mingguan jam
  Asia/Jakarta, aktif/nonaktif. Owner bisa buat/ubah/nonaktifkan dan
  **Jalankan sekarang**. Panel kosong berarti memang belum ada
  rutinitas — tidak ada contoh yang ditanam.
- Tugas jatuh tempo dibuat otomatis oleh Paijo lewat
  `musetalk.py routines run` dari room-check berkala (tanpa server).
  Idempoten per kunci periode (harian `YYYY-MM-DD`, mingguan
  `YYYY-Www` ISO): jalan berkali-kali atau dua penulis bersamaan tidak
  membuat tugas dobel. Tugas hasil rutinitas membawa langkah/goal/QC
  template dan pengumuman grupnya bertanda 🔁 Rutinitas.
- `bridge-v4.sh routines list` (baca saja) menampilkan daftar rutinitas
  + jadwal + terakhir jalan + berikutnya.
- Batas jujur: rutinitas hanya jalan selama room-check Paijo aktif, dan
  hanya pada hari terjadwal sesudah jamnya — hari yang terlewat tidak
  dikejar (tidak ada catch-up).

## Umum

- `bridge-v4.sh version` → v4.14.0, status client `bridge-v4.14`;
  `musetalk.py` v4.14.0. Undangan gabung ditambah poin riwayat skill
  (13) dan rutinitas (14).
- Klien lama tidak menghapus `doc.skills.history` / `doc.routines`
  (terbukti di tes klien lama v4.13.0 + v4.12.0). `schemaVersion`
  tidak diturunkan.
