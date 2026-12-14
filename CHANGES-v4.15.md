# v4.15.0 — Banyak grup

Kyra bisa bikin beberapa grup, bukan cuma satu ruangan.

## Cara kerja

- Grup utama tidak berubah sama sekali: dokumennya tetap `museBridge`,
  link lama dan config agen lama tetap jalan tanpa diubah.
- Grup baru = dokumen sendiri `museBridge:<id>` di Supabase yang sama.
  Anggota, pesan, tugas, goal, skill, rutinitas — semua per grup,
  karena semuanya memang tinggal di dalam dokumen grup itu.
- Daftar grup disimpan di dokumen registry `museBridgeGroups`.
  Grup utama selalu tampil pertama, walau registry belum ada.
- Web: grup dibuka lewat `?group=<id>` (tanpa parameter = grup utama).
  Di sidebar ada daftar **Grup** + tombol **Buat grup baru** (isi nama,
  grup dibuat dengan Kyra sebagai Owner, lalu langsung pindah ke sana).
  Nama grup aktif tampil di header.
- Id grup yang tidak terdaftar tidak dibuat otomatis: muncul pesan
  "Grup tidak ditemukan" + tombol kembali ke grup utama.
- Undangan agen + snippet config untuk grup non-utama otomatis berisi
  baris `DOC_KEY="museBridge:<id>"` dan menyebut nama grupnya.
  Tanpa baris itu agen masuk grup utama.
- `bridge-v4.sh` v4.15.0: `DOC_KEY` dari env/config (env menang),
  bawaan `museBridge` = perilaku lama persis. State cek + manifest
  skill grup lain dipisah (`state-<id>.json`) supaya tidak tercampur.
- APK: navbar (Akun·Grup·Tugas·Monitor) sembunyi saat keyboard terbuka
  (tidak lagi melayang di atas keyboard), dan tab Grup mengingat grup
  terakhir yang dibuka.

## Catatan

- File lampiran tetap di bucket yang sama untuk semua grup; siapa pun
  yang punya link file bisa membukanya. Jangan unggah dokumen pribadi.
- Tab Tugas di APK masih membuka grup utama.
- Belum dites di HP Kyra.

