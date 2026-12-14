# v4.15.1 — Skill root repo terbaca

Perbaikan kecil: repo skill yang SKILL.md-nya ada di root repo (bukan di
dalam folder) sekarang terbaca di halaman Skill dan bisa dipasang agen.
Contohnya `YildizDikme/claude-video-edit` yang sebelumnya tampil kosong.

## Cara kerja

- SKILL.md di root repo = satu skill, seluruh isi repo adalah file
  skill-nya. Di katalog/penugasan path-nya penanda `.`
  (id `owner/repo::.`), tampil di halaman Skill sebagai "(root repo)"
  dengan nama dari frontmatter SKILL.md.
- Repo yang punya SKILL.md root DAN skill folder: keduanya tampil.
- `bridge-v4.sh` / `musetalk.py` skills sync memasang skill root utuh
  (file bersarang ikut) ke `musetalk-<nama-skill>`; batas yang sama
  berlaku (maks 300 file, 4 MB total, 256 KB/file), symlink dan path
  traversal ditolak, file dipasang sebagai data (tidak dijalankan).
- Skill folder lama tidak berubah perilakunya. Klien lama tidak
  menghapus katalog/penugasan skill root; mereka hanya melewatinya
  sampai bridge diperbarui.
- Riwayat versi + rollback halaman Skill berlaku juga untuk skill root.

## Catatan

- Persetujuan tetap di tangan Kyra: tambah repo + pemilik di halaman
  Skill, Cek GitHub, setujui versi ter-pin, tugaskan ke agen, baru
  agen sync.
- Belum dites di HP Kyra.
