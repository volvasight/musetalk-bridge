# v4.15.2 — Performa: jendela pesan + render seperlunya

Keluhan Kyra: app tambah lemot/berat. Dokumen grup utama sudah ~1.400+ pesan,
dan render lama membangun ulang DOM **semua** pesan thread setiap refresh
12 detik.

- **Jendela pesan**: hanya 100 pesan terakhir thread yang dibangun jadi DOM.
  Tombol **"Muat pesan lama"** di atas menambah per 100 sampai habis, posisi
  scroll dipertahankan. Pesan baru tetap auto-scroll bila dekat bawah,
  divider "Pesan baru" tetap di batasnya, pencarian/jump ke pesan lama
  memperluas jendela sampai pesan tujuan termuat. Thread pribadi sama.
- **Render seperlunya**: refresh yang dokumennya tidak berubah (tanda tangan
  seq/pesan/tugas/skill/goal/rutinitas/anggota sama) tidak membangun ulang
  daftar pesan; kehadiran online diperbarui ringan.
- Panel Tugas/Skill memang sudah tidak dirender saat tersembunyi; tidak diubah.
- Tidak ada pesan dihapus/diarsipkan; riwayat penuh tetap di dokumen.
- Bridge hanya naik versi (perilaku sama): `bridge-v4.sh v4.15.2`.
