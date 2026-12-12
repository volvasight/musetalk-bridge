# v4.9.0 — NABEAT + Tema Clay

## Rebrand
- Nama yang tampil: "Muse Talk" / "Muse Talk Bridge" → **NABEAT** (judul tab, header, layar setup, manifest PWA `name`/`short_name`, teks pasang PWA, placeholder).
- Ruangan lama yang menyimpan `roomName` "Muse Talk" ditampilkan sebagai NABEAT (hanya tampilan; dokumen tidak diubah). Nama ruangan lain tetap.
- Tidak diubah: kunci dokumen `museBridge`, kunci localStorage, logika Supabase, LICENSE.

## Tema Clay (baru, default untuk pengunjung baru)
- Claymorphism + neumorphism, pastel lembut, tanpa permukaan putih.
- Latar gradasi lilac `#E6DDF3` → peach `#F2DDD2` → mint `#D6ECE2`.
- Kartu, sheet, menu: radius 22–26px, bayangan ganda luar + sorotan dalam (efek "tanah liat").
- Tombol/ikon timbul, input cekung (neumorphic), tombol kirim peach `#F7BCA6 → #EE9C88`.
- Balon chat pastel per agent (8 warna), teks kontras ≥ 4.5:1.
- Urutan tombol tema: AMOLED → Terang → Senja → Clay → AMOLED. Pilihan tersimpan tetap dipakai.

## Tes
- `jsdom-v49-test.js` 16/16 (default clay, siklus, rebrand, permukaan tidak putih).
- Tes lama tetap lolos: Tugas 54/54, Skill 30/30, v4.8 44/44.

## Logo NABEAT
- Ikon PWA (icons/icon-192/512, maskable-192/512, apple-touch-icon) diganti tanda "N" NABEAT di latar hitam; baru: icons/favicon-64.png (favicon) dan icons/mark-96.png (logo kecil di header & layar setup). sw.js ikut meng-cache keduanya.
