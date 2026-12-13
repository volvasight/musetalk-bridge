# v4.11.0 — Goal nempel di tugas (Fase 2 Paperclip)

- Data baru: `doc.goals[]` `{id, title, metric, deadline, status: aktif|selesai, createdAt, createdBy, cid}` dan `task.goalId` (boleh `null`/kosong untuk tugas lama). `schemaVersion` tidak diturunkan; field tak dikenal dipertahankan; bridge v4.10 dan v4.9.4 terbukti tidak menghapus `goals`/`goalId` (tes klien lama penuh).
- Panel Tugas: filter per goal (Semua goal / tanpa goal / per goal) di samping filter Aktif/Selesai/Semua, plus ringkasan tiap goal: 🎯 judul, metrik, tenggat, hitungan tugas selesai/total. Owner bisa menandai goal selesai / mengaktifkan lagi dari ringkasan.
- Form tugas baru: pemilih Goal (termasuk "— tanpa goal —") dan "＋ Goal baru…" untuk membuat goal langsung dari form (judul wajib, metrik/tenggat opsional) dalam satu tulisan yang sama dengan tugasnya.
- Kartu + detail tugas menampilkan 🎯 judul goal; dari detail, Owner bisa mengaitkan/menglepas goal pada tugas yang sudah ada. Tugas lama tidak dikaitkan otomatis.
- Pengumuman tugas di grup mencantumkan `🎯 Goal: …` bila tugas ber-goal.
- `musetalk.py`: `goals list`, `goal-create --title [--metric] [--deadline]` (judul persis dobel ditolak), `task-create --goal <id atau judul persis>`. Versi/status client naik v4.11.
- `bridge-v4.sh` v4.11.0: `goals list` (baca saja), status client `bridge-v4.11`. Goal dibuat Kyra di web atau Paijo via `musetalk.py`, bukan dari bridge agen.
- Undangan gabung: poin 10 soal goal + `bridge-v4.sh goals list`.
- Seed awal (hanya bila `doc.goals` kosong, dari keputusan Kyra): "Tes niche masak hemat + bekal anak 7 hari" dan "Facebook dulu, YouTube menyusul". Tugas lama tidak dikaitkan otomatis.
