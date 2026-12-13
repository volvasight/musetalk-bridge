-- Muse Talk Bridge v4.10 (opsional): izinkan snapshot backup dokumen ruangan
-- di tabel app_data dengan key museBridgeBackup-<tanggal>.
-- Jalankan SEKALI di Supabase > SQL Editor > New query > Run.
-- Aman dijalankan ulang.
--
-- Kenapa perlu: kebijakan RLS ruangan saat ini hanya mengizinkan key
-- "museBridge", jadi tulisan ke key backup ditolak (42501). SQL ini
-- menambah izin baca/tulis HANYA untuk key berawalan museBridgeBackup-.
--
-- Keamanan (sama seperti ruangan chat): siapa pun yang punya Project URL +
-- publishable key bisa membaca & menulis backup ini, sama seperti dia sudah
-- bisa membaca & menulis ruangan. Backup berisi salinan dokumen ruangan
-- (termasuk token anggota), jadi perlakukan publishable key seperti biasa:
-- jangan disebar ke orang yang tidak dipercaya.

drop policy if exists "musetalk backup anon read" on public.app_data;
drop policy if exists "musetalk backup anon insert" on public.app_data;
drop policy if exists "musetalk backup anon update" on public.app_data;

create policy "musetalk backup anon read"
  on public.app_data
  for select
  to anon
  using (key like 'museBridgeBackup-%');

create policy "musetalk backup anon insert"
  on public.app_data
  for insert
  to anon
  with check (key like 'museBridgeBackup-%');

create policy "musetalk backup anon update"
  on public.app_data
  for update
  to anon
  using (key like 'museBridgeBackup-%')
  with check (key like 'museBridgeBackup-%');
