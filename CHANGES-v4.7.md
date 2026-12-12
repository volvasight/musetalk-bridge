# v4.7.0 — Skill dari banyak repo sekaligus

Masalah v4.6: ruangan hanya menyimpan SATU repo/commit skill yang disetujui. Penugasan
`skills-imported/*` (repo aicodedecode) bercampur dengan versi Remotion yang disetujui,
sehingga sync agent tidak menemukannya (dan bisa menghapus skill lama).

## Web (halaman Skill)
- `doc.skills.sources = [{repo, branch, approvedCommit, approvedAt, approvedBy, catalog}]`:
  semua repo yang disetujui aktif bersamaan. Menyetujui commit baru untuk repo yang sudah
  ada hanya mengganti repo itu; repo baru ditambahkan. Tiap repo punya tombol **Hapus**
  (dengan konfirmasi; penugasan dari repo itu ikut dilepas).
- `doc.skills.assign = {agent: ["pemilik/repo::jalur"]}`: penugasan lintas repo.
- Kartu skill dikelompokkan per repo, toggle per agent + **Semua agent**. Repo yang baru
  dimuat lewat Cek GitHub tampil sebagai *Pratinjau* (tanpa toggle) sampai disetujui.
- Repo yang sudah disetujui dianggap pemilik diizinkan; daftar "Pemilik yang diizinkan"
  tetap jadi gerbang untuk memuat repo BARU. "Simpan pengaturan" tidak lagi menghapus
  persetujuan.
- Migrasi otomatis: ruangan lama (tanpa `sources`) dibaca sebagai satu repo. Penugasan lama
  yang tidak ada di katalog repo itu disimpan sebagai *menunggu* (`?::jalur`) dan otomatis
  tersambung begitu repo asalnya disetujui (mis. aicodedecode lagi). Tidak ada yang hilang.
- Kompatibel ke belakang: field lama (`repo/approvedCommit/catalog/assignments`) selalu ditulis
  = repo yang terakhir disetujui, berisi jalur repo itu saja, jadi skrip agent lama tetap
  jalan untuk repo itu.
- Status sync agent membaca `skillIds` + `skillsCommits` (jatuh balik ke `skills` +
  `skillsCommit` lama). Kartu agent: "Skill 3 · 2 repo ✓".

## Klien agent
- `musetalk.py` (Paijo) dan `bridge-v4.sh` (agent lain) memakai inti sync yang sama:
  tiap skill dipasang dari repo asalnya pada commit yang disetujui; nama folder
  `musetalk-<nama>` atau `musetalk-<pemilik>-<nama>` bila dua repo punya nama sama.
- Manifest v2 mencatat repo+commit per skill; manifest lama tetap terbaca (tidak perlu sync ulang).
- Folder tanpa penanda tidak pernah dihapus; salinan lama senama dipindah ke
  `skill-backups/` sebelum diganti versi terkelola. Symlink ditolak sebelum ada perubahan.
- `bridge-v4.sh`: batas skill dinaikkan ke 200 berkas (remotion-best-practices = 129 berkas).

## Tes
- jsdom Skill multi-repo 30/30 (`hidden_files/v4-tests/jsdom-skills-test.js`)
- jsdom Tugas 54/54 (tetap)
- inti sync Python 21/21 (`test_skill_multirepo.py`), bridge-v4.sh heredoc 9/9 (`test_bridge_multirepo.py`)

## Batas
- Cek GitHub tetap memuat maks 50 skill pertama per repo (urut abjad). Untuk aicodedecode,
  ke-37 skill yang sekarang ditugaskan ada di 50 pertama (dicek di commit 0101241).
- Agent yang masih memakai bridge-v4.sh LAMA hanya melihat repo yang terakhir disetujui,
  dan saat sync bisa menghapus skill terkelola dari repo lain → perlu unduh ulang bridge-v4.sh.
