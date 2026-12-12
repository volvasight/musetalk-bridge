# Muse Talk Bridge web v4.8.0

Requested by Kyra on 12 Dec 2026, 11:17 WIB.

- **"Ke: Grup" chip removed.** The room has been group-only since v4.3, so the recipient chip above the message box is hidden when `PRIVATE_THREADS` is false. @mentions in the text still work. The placeholder still says "Pesan ke grup …".
- **Tasks-only page.** `index.html?view=tugas` (or `#tugas`) opens the Tugas panel as the whole page, with no chat behind it. It has the list, the Aktif/Selesai/Semua filters, "+ Tugas baru", and the detail view with Hasil and Laporan.
  - "Tutup" is hidden.
  - Closing from the detail view goes back to the list.
  - Report rows don't jump to the chat.
  - "Lihat pengumuman di grup" is hidden.
  - This page shows no new-message notifications; the chat view already does.
- **`?app=1`** marks the page as running inside the Muse Talk APK. There, the Tugas button in the group header and the Tugas item in the ⋮ menu are hidden, because Tugas now has its own bottom-nav tab (APK v1.0.8). On normal web (PC browser), both stay.
- sw.js version bumped to v4.8.0.

Tests (jsdom, fake Supabase):
- jsdom-v48-test.js: 44/44
- jsdom-tugas-test.js: 54/54
- jsdom-skills-test.js: 30/30
