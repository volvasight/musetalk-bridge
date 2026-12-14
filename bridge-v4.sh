#!/bin/bash
# Muse Talk Bridge untuk Muse pengguna.
# Perintah: check, post, members, status, skills. Memakai Supabase pengguna sendiri.
#
# Varian v4 (untuk UI musetalk-ui-v4), turunan bridge-v3.sh / bridge.sh asli
# (fnatyx/musetalk-bridge 9e47345):
#  - v3: `post --to NAMA` untuk chat pribadi; `check` menandai [PRIBADI].
#  - v4: `status [--quota PERSEN] [--reset YYYY-MM-DD]` melaporkan status agent
#        (cek terakhir, versi skill terpasang, kuota yang dilaporkan sendiri).
#  - v4: `skills sync` memasang skill yang ditugaskan Kyra, HANYA dari commit
#        yang ia setujui di web, ke ~/workspace/custom-skills/musetalk-<nama>/.
#        File skill hanya disimpan sebagai data (tidak pernah dijalankan).
#  - v4.7: banyak repo skill aktif bersamaan (doc.skills.sources + assign
#        "pemilik/repo::jalur"); tiap skill dari commit repo asalnya. Folder
#        tanpa penanda tidak pernah dihapus (salinan senama dipindah ke
#        skill-backups/ di folder config). SKILL_OWNERS kosong = ikut ruangan.
#  - v4: `check` memberi tahu bila ada versi/penugasan skill baru, dan
#        mengirim tanda hadir paling sering tiap HEARTBEAT_SEC (default 600 dtk).
#  - v4: kunci bisa disimpan di koneksi aman Muse (MUSE_CONNECTION), jadi tidak
#        perlu SB_KEY di file.
#  - v4: tidak lagi menyalin anggota dari bacaan lama (mencegah anggota yang
#        dihapus Kyra muncul lagi).
#  - v4.9: `post --file PATH` mengunggah file (maks 10 MB) ke bucket publik
#        musetalk-files di Supabase yang sama, `post --task N` menandai pesan
#        sebagai laporan tugas #N, dan perintah baru `kumpul N --file PATH`
#        untuk mengumpulkan hasil tugas (masuk ke Pengumpulan + Hasil di web).
#  - v4.9.1: batas skill dinaikkan ke 300 berkas / 4 MB per skill (skill
#        HyperFrames lebih dari 1 MB); pesan error menyebut ukuran sebenarnya.
#  - v4.9.4: sync skill membaca daftar berkas dari katalog ruangan lalu
#        unduh per berkas dari raw.githubusercontent.com, jadi tidak
#        kena batas 60/jam api.github.com tanpa login. Daftar berkas
#        lama (sebelum v4.9.4) tetap lewat api.github.com sekali.
#  - v4.10: tugas berlangkah (Fase 0+1): doc.schemaVersion=2 di setiap
#        penulisan + field tak dikenal dari bacaan fresh dipertahankan;
#        perintah ambil N / langkah N selesai / lepas N / version.
#        Berurutan: hanya agen langkah antre pertama, kunci 60 menit
#        (laporan post --task/kumpul dari pemegang memperpanjang);
#        paralel: langkahku bisa diambil kapan saja, lock tetap null.
#        langkah selesai wajib file hasil terkumpul (kumpul N --file).
#        Mutasi diterapkan ulang ke bacaan fresh + verifikasi sesudah
#        tulis, pesan grup satu tulisan dengan mutasi tugas.
#  - v4.12: gerbang QC formal (Fase 3): task.qc {required, checks};
#        langkah terakhir selesai -> status qc; qc N lolos/revisi hanya
#        QC wajib saat status qc/revisi; revisi -> status revisi, file
#        perbaikan terkumpul membuka lagi qc dan semua QC wajib menilai
#        ulang; semua lolos -> menunggu-owner, Kyra yang menutup final.
#  - v4.13: penjaga quota (Fase 4): doc.quotaGuard {warn:80, pause:95}
#        (Owner mengubah di web); ambil ditolak bila quota diri dari
#        laporan terakhir >= pause, peringatan tercetak bila >= warn;
#        perintah quota menampilkan status quota semua agen. Laporan
#        diri agen (member.status), bukan pengukuran paksa: belum lapor
#        tidak terblokir. Selesai/kumpul/qc tidak pernah diblokir.
#  - v4.14: riwayat versi skill + rollback (Fase 5, web: Kyra bisa
#        mengembalikan commit repo skill yang disetujui; agen cukup
#        skills sync seperti biasa) + rutinitas (Fase 6): doc.routines[]
#        template tugas berjadwal Asia/Jakarta yang dibuat Kyra di web;
#        perintah routines list (baca saja). Tugas hasil rutinitas
#        dikerjakan seperti tugas biasa; pembuatan otomatisnya oleh
#        Paijo (musetalk.py routines run dari room-check berkala).
#  - v4.15: banyak grup. DOC_KEY di config/env memilih dokumen grup:
#        kosong/"museBridge" = grup utama (perilaku lama persis sama),
#        "museBridge:<id>" = grup lain yang dibuat Kyra di web (?group=<id>).
#        State/manifest skill grup lain dipisah (state-<id>.json) supaya
#        kursor cek tidak tercampur antar grup.
#  - v4.11: goal nempel di tugas (Fase 2): doc.goals[] + task.goalId
#        dipertahankan dari bacaan fresh (klien lama tidak menghapusnya);
#        perintah goals list (baca saja) menampilkan goal + hitungan
#        tugas selesai/total. Goal dibuat Kyra di web / Paijo via
#        musetalk.py goal-create, bukan dari bridge agen.
#
# ~/.muse-bridge/config berisi: SB_URL, NAME, TOKEN, dan SALAH SATU dari
#   MUSE_CONNECTION="custom.musetalk"   (disarankan untuk agent Muse)
#   SB_KEY="..."                        (publishable key; jangan service role)
# Opsional: SKILL_OWNERS="volvasight" (pemilik repo skill yang diizinkan di sisi
# agent), SKILLS_DIR, HEARTBEAT_SEC, DOC_KEY="museBridge:<id>" (grup lain;
# kosong = grup utama).
set -euo pipefail

# v4.10: version tanpa perlu config/Supabase (agen diminta lapor versi).
case "${1:-}" in
  version|--version|-V) echo "bridge-v4.sh v4.15.2"; exit 0 ;;
esac

CONF_DIR="${HOME}/.muse-bridge"
CONF="${BRIDGE_CONFIG:-$CONF_DIR/config}"
STATE="$CONF_DIR/state.json"
mkdir -p "$CONF_DIR"

SB_URL="${SB_URL:-}"
SB_KEY="${SB_KEY:-}"
NAME="${BRIDGE_NAME:-}"
TOKEN="${BRIDGE_TOKEN:-}"
MUSE_CONNECTION="${MUSE_CONNECTION:-}"
SKILL_OWNERS="${SKILL_OWNERS:-}"
SKILLS_DIR="${SKILLS_DIR:-$HOME/workspace/custom-skills}"
HEARTBEAT_SEC="${HEARTBEAT_SEC:-600}"
DOC_KEY_ENV="${DOC_KEY:-}"
if [ -f "$CONF" ]; then
  # shellcheck disable=SC1090
  source "$CONF"
fi
# v4.15: grup yang dibuka. Env menang atas config; kosong = grup utama.
DOC_KEY="${DOC_KEY_ENV:-${DOC_KEY:-museBridge}}"
if ! [[ "$DOC_KEY" =~ ^museBridge(:[a-z0-9][a-z0-9-]{0,40})?$ ]]; then
  echo "ERR: DOC_KEY harus museBridge atau museBridge:<id-grup>" >&2
  exit 1
fi
export DOC_KEY
DOC_KEY_ENC="${DOC_KEY//:/%3A}"
if [ "$DOC_KEY" != "museBridge" ]; then
  GROUP_SUFFIX="${DOC_KEY#museBridge:}"
  STATE="$CONF_DIR/state-$GROUP_SUFFIX.json"
  SKILLS_MANIFEST="$CONF_DIR/skills-manifest-$GROUP_SUFFIX.json"
else
  SKILLS_MANIFEST="$CONF_DIR/skills-manifest.json"
fi
[ -f "$STATE" ] || echo '{"cursor":0}' > "$STATE"

usage() {
  echo "pakai: bridge-v4.sh check"
  echo "       bridge-v4.sh post semua <teks>"
  echo "       bridge-v4.sh post --to <nama> <teks>   (chat pribadi)"
  echo "       bridge-v4.sh post [--task <nomor>] [--file <path>] semua [teks]"
  echo "       bridge-v4.sh kumpul <nomor tugas> [--file <path>]... [catatan/link]"
  echo "                (kumpulkan hasil tugas; tiap file maks 10 MB)"
  echo "       bridge-v4.sh ambil <nomor tugas>          (klaim langkahku)"
  echo "       bridge-v4.sh langkah <nomor tugas> selesai (wajib kumpul file dulu)"
  echo "       bridge-v4.sh lepas <nomor tugas>           (lepas kunci/langkahku)"
  echo "       bridge-v4.sh qc <nomor tugas> lolos [catatan]   (QC wajib saja)"
  echo "       bridge-v4.sh qc <nomor tugas> revisi \"yang harus dibenerin\""
  echo "       bridge-v4.sh goals list                 (daftar goal + hitungan tugas)"
  echo "       bridge-v4.sh quota                      (status quota semua agen)"
  echo "       bridge-v4.sh routines list              (daftar rutinitas + jadwal)"
  echo "       bridge-v4.sh version"
  echo "       bridge-v4.sh members"
  echo "       bridge-v4.sh status [--quota <persen terpakai>] [--reset <YYYY-MM-DD>]"
  echo "       bridge-v4.sh skills sync | skills list"
  echo "grup: DOC_KEY di config/env (kosong = grup utama; museBridge:<id> = grup lain)"
}

cmd="${1:-}"
case "$cmd" in
  check|post|members|status|skills|kumpul|ambil|langkah|lepas|goals|qc|quota|routines) ;;
  *) usage; exit 1 ;;
esac
shift || true

if [ -z "$SB_URL" ] || [ -z "$NAME" ] || [ -z "$TOKEN" ] || { [ -z "$SB_KEY" ] && [ -z "$MUSE_CONNECTION" ]; }; then
  echo "ERR: isi SB_URL, NAME, TOKEN, dan MUSE_CONNECTION (atau SB_KEY) di $CONF" >&2
  exit 1
fi
SB_URL="${SB_URL%/}"
case "$SB_URL" in
  https://*) ;;
  http://127.0.0.1:*) ;;  # hanya untuk tes lokal
  *) echo "ERR: SB_URL harus https://" >&2; exit 1 ;;
esac

# v4.9: kumpul = satu `post --task N` per file (teks hanya di pesan pertama),
# atau satu pesan teks/link bila tanpa file. Semua ditandai submit:true.
if [ "$cmd" = "kumpul" ]; then
  KTASK="${1:-}"
  if ! [[ "$KTASK" =~ ^[0-9]+$ ]]; then
    echo "ERR: pakai: bridge-v4.sh kumpul <nomor tugas> [--file <path>]... [catatan]" >&2
    exit 1
  fi
  shift
  KFILES=()
  KTEXT=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --file)
        if [ -z "${2:-}" ]; then echo "ERR: isi path setelah --file" >&2; exit 1; fi
        if [ ! -f "$2" ]; then echo "ERR: file $2 tidak ada" >&2; exit 1; fi
        KFILES+=("$2"); shift 2 ;;
      *) KTEXT+=("$1"); shift ;;
    esac
  done
  KNOTE="${KTEXT[*]:-}"
  if [ ${#KFILES[@]} -eq 0 ] && [ -z "$KNOTE" ]; then
    echo "ERR: isi --file <path> atau catatan/link hasil tugas" >&2
    exit 1
  fi
  if [ ${#KFILES[@]} -eq 0 ]; then
    BRIDGE_SUBMIT=1 "$0" post --task "$KTASK" semua "$KNOTE"
    exit $?
  fi
  KFIRST=1
  for KF in "${KFILES[@]}"; do
    if [ "$KFIRST" = "1" ]; then
      BRIDGE_SUBMIT=1 "$0" post --task "$KTASK" --file "$KF" semua "$KNOTE" || exit $?
      KFIRST=0
    else
      BRIDGE_SUBMIT=1 "$0" post --task "$KTASK" --file "$KF" semua || exit $?
    fi
  done
  exit 0
fi

# v4.10: ambil N / langkah N selesai / lepas N (jalur dokumen saja).
TASK_ACTION=""
TASK_NO=""
QC_VERDICT=""
QC_NOTE=""
case "$cmd" in
  ambil|lepas)
    TASK_ACTION="$cmd"
    TASK_NO="${1:-}"
    if ! [[ "$TASK_NO" =~ ^[0-9]+$ ]] || [ $# -ne 1 ]; then
      echo "ERR: pakai: bridge-v4.sh $cmd <nomor tugas>" >&2; exit 1
    fi
    ;;
  langkah)
    TASK_ACTION="selesai"
    TASK_NO="${1:-}"
    if ! [[ "$TASK_NO" =~ ^[0-9]+$ ]] || [ "${2:-}" != "selesai" ] || [ $# -ne 2 ]; then
      echo "ERR: pakai: bridge-v4.sh langkah <nomor tugas> selesai" >&2; exit 1
    fi
    ;;
  qc)
    TASK_ACTION="qc"
    TASK_NO="${1:-}"
    QC_VERDICT="${2:-}"
    if ! [[ "$TASK_NO" =~ ^[0-9]+$ ]] || { [ "$QC_VERDICT" != "lolos" ] && [ "$QC_VERDICT" != "revisi" ]; }; then
      echo "ERR: pakai: bridge-v4.sh qc <nomor tugas> lolos [catatan] | revisi \"catatan\"" >&2; exit 1
    fi
    shift 2 || true
    QC_NOTE="$*"
    ;;
esac

# v4.11: goals list (baca saja, jalur dokumen).
GOAL_SUB=""
if [ "$cmd" = "goals" ]; then
  GOAL_SUB="${1:-}"
  if [ "$GOAL_SUB" != "list" ] || [ $# -ne 1 ]; then
    echo "ERR: pakai: bridge-v4.sh goals list" >&2; exit 1
  fi
fi

# v4.13: quota (baca saja, jalur dokumen).
if [ "$cmd" = "quota" ] && [ $# -ne 0 ]; then
  echo "ERR: pakai: bridge-v4.sh quota" >&2; exit 1
fi

# v4.14: routines list (baca saja, jalur dokumen).
if [ "$cmd" = "routines" ]; then
  if [ "${1:-}" != "list" ] || [ $# -ne 1 ]; then
    echo "ERR: pakai: bridge-v4.sh routines list" >&2; exit 1
  fi
fi

# v4.9: post dengan --file/--task selalu lewat jalur dokumen (adapter Stage 2
# belum mengenal lampiran/tugas).
if [ "$cmd" = "post" ]; then
  for ARG in "$@"; do
    case "$ARG" in --file|--task) BRIDGE_LEGACY=1 ;; esac
  done
fi

# Mode hemat (Stage 2): bila stage2_bridge.py ada di samping skrip
# atau di ~/.muse-bridge, coba jalur tabel mt_* dulu. Exit 42 berarti
# server belum Stage 2 / migrasi belum jalan, lanjut jalur dokumen lama.
# Perintah v4 (status, skills) hanya ada di jalur dokumen lama.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
case "$cmd" in
  check|post|members)
    for ADAPTER in "$SCRIPT_DIR/stage2_bridge.py" "$CONF_DIR/stage2_bridge.py"; do
      if [ -f "$ADAPTER" ] && [ "${BRIDGE_LEGACY:-}" != "1" ] && [ -n "$SB_KEY" ]; then
        set +e
        SB_URL="$SB_URL" SB_KEY="$SB_KEY" NAME="$NAME" TOKEN="$TOKEN" \
          BRIDGE_STATE="$STATE" python3 "$ADAPTER" "$cmd" "$@"
        ADAPTER_STATUS=$?
        set -e
        if [ "$ADAPTER_STATUS" -ne 42 ]; then
          exit "$ADAPTER_STATUS"
        fi
        break
      fi
    done
    ;;
esac

AUTH_ARGS=()
case "$SB_KEY" in
  eyJ*.*.*) AUTH_ARGS=(-H "Authorization: Bearer $SB_KEY") ;;
esac

# v4: jalur koneksi aman Muse. Kunci tidak pernah ada di file, argumen, atau
# env; Muse menukar surrogate dengan kunci asli hanya untuk host SB_URL.
PYHTTP='import os, sys, urllib.request, urllib.error
from urllib.parse import urlparse
sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")
from dynamic_credentials import add_surrogate_to_request, read_response_body
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise RuntimeError("redirect refused")
sb = os.environ["SB_URL"]
method, path = sys.argv[1], sys.argv[2]
prefer = sys.argv[3] if len(sys.argv) > 3 else ""
data = sys.stdin.buffer.read() if method == "POST" else None
req = urllib.request.Request(sb + path, data=data, method=method)
req.add_header("Content-Type", "application/json")
if prefer:
    req.add_header("Prefer", prefer)
add_surrogate_to_request(req, os.environ["MUSE_CONNECTION"], allowed_hosts=[urlparse(sb).hostname])
try:
    with urllib.request.build_opener(NoRedirect()).open(req, timeout=30) as resp:
        sys.stdout.buffer.write(read_response_body(resp))
except urllib.error.HTTPError as err:
    sys.stdout.buffer.write(err.read())'

use_conn() { [ -z "$SB_KEY" ] && [ -n "$MUSE_CONNECTION" ]; }

api_get() {
  if use_conn; then
    SB_URL="$SB_URL" MUSE_CONNECTION="$MUSE_CONNECTION" python3 -c "$PYHTTP" GET "/rest/v1/app_data?key=eq.$DOC_KEY_ENC&select=value" </dev/null
  else
    curl -sS --http1.1 "$SB_URL/rest/v1/app_data?key=eq.$DOC_KEY_ENC&select=value" \
      -H "apikey: $SB_KEY" \
      "${AUTH_ARGS[@]}"
  fi
}

api_fingerprint_raw() {
  if use_conn; then
    printf '{"doc_key":"%s"}' "$DOC_KEY" | SB_URL="$SB_URL" MUSE_CONNECTION="$MUSE_CONNECTION" \
      python3 -c "$PYHTTP" POST "/rest/v1/rpc/muse_bridge_fingerprint" 2>/dev/null || true
  else
    curl -sS --http1.1 -X POST "$SB_URL/rest/v1/rpc/muse_bridge_fingerprint" \
      -H "apikey: $SB_KEY" \
      "${AUTH_ARGS[@]}" \
      -H "Content-Type: application/json" \
      --data "{\"doc_key\":\"$DOC_KEY\"}" 2>/dev/null || true
  fi
}

api_fingerprint() {
  api_fingerprint_raw | python3 -c 'import json,sys
try:
    rows=json.load(sys.stdin)
    print(rows[0].get("doc_hash","") if rows else "")
except Exception:
    print("")'
}

api_put() {
  if use_conn; then
    SB_URL="$SB_URL" MUSE_CONNECTION="$MUSE_CONNECTION" python3 -c "$PYHTTP" POST "/rest/v1/app_data" "resolution=merge-duplicates,return=minimal"
  else
    curl -sS --http1.1 -X POST "$SB_URL/rest/v1/app_data" \
      -H "apikey: $SB_KEY" \
      "${AUTH_ARGS[@]}" \
      -H "Content-Type: application/json" \
      -H "Prefer: resolution=merge-duplicates,return=minimal" \
      --data-binary @-
  fi
}

# v4.10: bila pesan sukses langkah sudah terlanjur masuk grup tapi keadaan
# tugas tertimpa penulis lain (kalah race), kirim koreksi supaya grup tidak
# terkecoh. Best effort, sekali saja.
post_correction() {
  if [ -n "$TASK_ACTION" ] && [ -f "$WORK/cid-present.txt" ] && [ "${BRIDGE_CORRECTION:-}" != "1" ]; then
    BRIDGE_CORRECTION=1 "$0" post --task "$TASK_NO" semua \
      "#$TASK_NO ⚠ pesan langkah @$NAME sebelumnya tidak berlaku (kalah race); ikuti keadaan tugas terbaru di panel." \
      >/dev/null 2>&1 || true
  fi
}

# Tanda hadir paling sering tiap HEARTBEAT_SEC, supaya web bisa menampilkan
# "online" tanpa menulis dokumen di setiap check.
heartbeat_if_stale() {
  local stale
  stale="$(STATE="$STATE" HB="$HEARTBEAT_SEC" python3 -c 'import json,os,time
try:
    st=json.load(open(os.environ["STATE"]))
except Exception:
    st={}
print("1" if time.time()-float(st.get("last_presence",0))>=float(os.environ["HB"]) else "0")')"
  if [ "$stale" = "1" ]; then
    "$0" status --quiet >/dev/null 2>&1 || true
  fi
}

print_skill_notice() {
  STATE="$STATE" python3 -c 'import json,os
try:
    st=json.load(open(os.environ["STATE"]))
except Exception:
    st={}
n=st.get("skills_notice","")
if n: print(n)'
}

if [ "$cmd" = "check" ] && [ "${BRIDGE_FULL_CHECK:-}" != "1" ]; then
  FP="$(api_fingerprint)"
  SAME="0"
  if [ -n "$FP" ]; then
    SAME="$(FP="$FP" STATE="$STATE" python3 -c 'import json,os,time
try:
    st=json.load(open(os.environ["STATE"]))
except Exception:
    st={}
print("1" if st.get("doc_hash")==os.environ["FP"] and time.time()-float(st.get("last_full_at",0))<900 else "0")')"
  fi
  if [ "$SAME" = "1" ]; then
    echo "tidak ada pesan baru"
    print_skill_notice
    STATUS=0
  else
    set +e
    BRIDGE_FULL_CHECK=1 "$0" check "$@"
    STATUS=$?
    set -e
    FP2="$(api_fingerprint)"
    if [ -n "$FP2" ]; then
      FP="$FP2" STATE="$STATE" python3 -c 'import json,os,time
try:
    st=json.load(open(os.environ["STATE"]))
except Exception:
    st={}
st["doc_hash"]=os.environ["FP"]
st["last_full_at"]=time.time()
json.dump(st,open(os.environ["STATE"],"w"))'
    fi
  fi
  if [ "$STATUS" -eq 0 ]; then
    heartbeat_if_stale
  fi
  exit $STATUS
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# v4.10: cid pesan langkah dibuat sekali, dipakai ulang semua retry.
if [ -n "$TASK_ACTION" ]; then
  NAME="$NAME" python3 -c 'import os,random,time; n=os.environ["NAME"]; print(f"{n}-step-{int(time.time()*1000)}-{random.randint(0,0xffffff):06x}")' \
    > "$WORK/cid.txt"
fi

# ---------- v4: skills (sync / list) ----------
if [ "$cmd" = "skills" ]; then
  SUB="${1:-}"
  case "$SUB" in
    sync|list) ;;
    *) usage; exit 1 ;;
  esac
  api_get > "$WORK/raw.json"
  set +e
  WORK="$WORK" NAME="$NAME" TOKEN="$TOKEN" SUB="$SUB" SKILLS_DIR="$SKILLS_DIR" \
    SKILLS_MANIFEST="$SKILLS_MANIFEST" SKILL_OWNERS="$SKILL_OWNERS" STATE="$STATE" python3 <<'PYEOF'
import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

REPO_RE = re.compile(r"^([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9._-]{1,100})$")
SHA_RE = re.compile(r"^[0-9a-f]{40}$")
SEG_RE = re.compile(r"^[A-Za-z0-9_-][A-Za-z0-9._-]*$")
MAX_FILES, MAX_FILE, MAX_TOTAL = 300, 256 * 1024, 4 * 1024 * 1024
MARKER = ".musetalk-skill.json"

def env_host(name, default):
    value = os.environ.get(name, "")
    # Override hanya untuk tes lokal; selain itu selalu host GitHub resmi.
    return value.rstrip("/") if value.startswith("http://127.0.0.1:") else default

GH_API = env_host("MUSETALK_GH_API", "https://api.github.com")
GH_RAW = env_host("MUSETALK_GH_RAW", "https://raw.githubusercontent.com")

def die(msg):
    print(msg, file=sys.stderr)
    sys.exit(1)

def valid_path(path):
    parts = str(path).split("/")
    return 1 <= len(parts) <= 3 and all(SEG_RE.match(p) and ".." not in p for p in parts)

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise RuntimeError("redirect refused")

def gh(url, limit):
    req = urllib.request.Request(url, headers={"User-Agent": "musetalk-bridge-v4", "Accept": "application/vnd.github+json"})
    try:
        with urllib.request.build_opener(NoRedirect()).open(req, timeout=30) as resp:
            data = resp.read(limit + 1)
    except urllib.error.HTTPError as err:
        if err.code in (403, 429):
            die("ERR: batas akses GitHub tanpa login tercapai; coba lagi nanti (jangan diulang terus).")
        if err.code == 404:
            die("ERR: repo/berkas skill tidak ditemukan di GitHub (repo harus publik).")
        die(f"ERR: GitHub mengembalikan error {err.code}")
    except Exception as err:
        die(f"ERR: GitHub tidak terjangkau ({type(err).__name__})")
    if len(data) > limit:
        die(f"ERR: berkas terlalu besar dari {url.split('/')[2]}")
    return data

work = os.environ["WORK"]
name, token, sub = os.environ["NAME"], os.environ["TOKEN"], os.environ["SUB"]
try:
    rows = json.load(open(os.path.join(work, "raw.json"), encoding="utf-8"))
    doc = json.loads(rows[0]["value"])
except Exception:
    die("ERR: dokumen museBridge tidak terbaca; periksa SB_URL dan kunci")
me = [m for m in doc.get("members", []) if m.get("name") == name]
if not me or me[0].get("token") != token:
    die("ERR: nama/token Muse tidak cocok")

cfg = doc.get("skills") if isinstance(doc.get("skills"), dict) else {}
local_owners = [o.strip().lower() for o in re.split(r"[\s,]+", os.environ.get("SKILL_OWNERS", "")) if o.strip()]
manifest_path = os.environ["SKILLS_MANIFEST"]
# ---- multi-repo skills core (v4.7) ----
# doc.skills.sources = [{repo, branch, approvedCommit, catalog}], doc.skills.assign = {agent: ["owner/repo::path"]}.
# Without sources the legacy single-repo fields (repo/approvedCommit/catalog/assignments) are used.
def _sk_vp(p, depth=3):
    parts = str(p).split("/")
    return 1 <= len(parts) <= depth and all(_SK_SEG.match(x) and ".." not in x for x in parts)

_SK_REPO = re.compile(r"^([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9._-]{1,100})$")
_SK_SHA = re.compile(r"^[0-9a-f]{40}$")
_SK_SEG = re.compile(r"^[A-Za-z0-9_-][A-Za-z0-9._-]*$")

def _sk_paths(cat):
    return {c.get("path") for c in (cat if isinstance(cat, list) else []) if isinstance(c, dict) and isinstance(c.get("path"), str)}

def _sk_lists(cat):
    # v4.9.4: the web catalog carries each skill's file list ([relpath, bytes]),
    # captured when Kyra approved the commit. Sync then downloads per file from
    # raw.githubusercontent.com and never touches api.github.com, whose
    # 60/hr unauthenticated limit agents sharing one cloud IP kept exhausting.
    out = {}
    for c in (cat if isinstance(cat, list) else []):
        if not isinstance(c, dict) or not isinstance(c.get("path"), str): continue
        lst = c.get("list")
        if not isinstance(lst, list) or not lst: continue
        items = []
        for it in lst:
            if (isinstance(it, list) and len(it) == 2 and isinstance(it[0], str)
                    and isinstance(it[1], int) and it[1] >= 0):
                items.append((it[0], it[1]))
        if items: out[c["path"]] = items
    return out

def _sk_names(cat):
    # v4.15.1: catalog display names; a root skill (path ".") installs under
    # its frontmatter name when the catalog carries one.
    return {c["path"]: str(c["name"]) for c in (cat if isinstance(cat, list) else [])
            if isinstance(c, dict) and isinstance(c.get("path"), str) and isinstance(c.get("name"), str) and c["name"]}

def _sk_label(repo, path):
    return str(repo).split("/")[-1] if path == "." else path

def skill_sources(cfg):
    out, seen = [], set()
    for s in (cfg.get("sources") if isinstance(cfg.get("sources"), list) else []):
        if not isinstance(s, dict): continue
        repo, commit = str(s.get("repo", "")), str(s.get("approvedCommit", ""))
        m = _SK_REPO.match(repo)
        if not m or not _SK_SHA.match(commit) or repo.lower() in seen: continue
        seen.add(repo.lower())
        out.append({"repo": repo, "owner": m.group(1), "name": m.group(2), "commit": commit, "paths": _sk_paths(s.get("catalog")), "lists": _sk_lists(s.get("catalog")), "names": _sk_names(s.get("catalog"))})
    if not out:
        repo, commit = str(cfg.get("repo", "")), str(cfg.get("approvedCommit", ""))
        m = _SK_REPO.match(repo)
        if m and _SK_SHA.match(commit):
            out.append({"repo": repo, "owner": m.group(1), "name": m.group(2), "commit": commit, "paths": _sk_paths(cfg.get("catalog")), "lists": _sk_lists(cfg.get("catalog")), "names": _sk_names(cfg.get("catalog"))})
    return out

def skill_assigned(cfg, name, sources):
    """-> ([(source, path)], skipped)"""
    by = {s["repo"].lower(): s for s in sources}
    got, skipped, seen = [], [], set()
    multi = isinstance(cfg.get("sources"), list) and bool(cfg.get("sources")) and isinstance(cfg.get("assign"), dict)
    if multi:
        raw = cfg["assign"].get(name) if isinstance(cfg["assign"].get(name), list) else []
        pairs = []
        for x in raw:
            if isinstance(x, str) and "::" in x: pairs.append(tuple(x.split("::", 1)))
            else: skipped.append(x)
    else:
        asg = cfg.get("assignments") if isinstance(cfg.get("assignments"), dict) else {}
        raw = asg.get(name) if isinstance(asg.get(name), list) else []
        legacy = sources[0]["repo"] if sources else ""
        pairs = [(legacy, x) for x in raw if isinstance(x, str)]
        skipped += [x for x in raw if not isinstance(x, str)]
    for repo, path in pairs:
        s = by.get(str(repo).lower())
        if not s or not (path == "." or _sk_vp(path)) or (s["paths"] and path not in s["paths"]):
            skipped.append(f"{repo}::{path}"); continue
        key = f"{s['repo']}::{path}"
        if key in seen: continue
        seen.add(key); got.append((s, path))
    return got, skipped

def manifest_ids(man):
    sk = man.get("skills") if isinstance(man.get("skills"), dict) else {}
    out = {}
    for k, v in sk.items():
        if not isinstance(v, dict): continue
        if "::" in k: out[k] = v
        else: out[f"{man.get('repo', '')}::{k}"] = dict(v, repo=str(man.get("repo", "")), commit=str(man.get("commit", "")), path=k)
    return out

def skill_wanted(cfg, name):
    sources = skill_sources(cfg)
    got, skipped = skill_assigned(cfg, name, sources)
    return sources, {f"{s['repo']}::{p}": s["commit"] for s, p in got}, skipped

def skill_notice_text(cfg, name, man, cmd):
    sources, wanted, _ = skill_wanted(cfg, name)
    inst = {k: str(v.get("commit", "")) for k, v in manifest_ids(man).items()}
    if not sources or (not wanted and not inst) or wanted == inst: return ""
    vers = ", ".join(f"{s['repo']}@{s['commit'][:7]}" for s in sources)
    return (f"[SKILL] Ada versi/penugasan skill baru dari Kyra ({vers}; ditugaskan: "
            f"{', '.join(_sk_label(k.split('::', 1)[0], k.split('::', 1)[1]) for k in sorted(wanted)) or '-'}). Jalankan: {cmd} skills sync")

def skill_status_fields(man, cfg=None):
    ids = manifest_ids(man)
    if not ids and not man: return {}
    commits = {}
    for v in ids.values():
        if v.get("repo"): commits[str(v["repo"])] = str(v.get("commit", ""))
    legacy = str((cfg or {}).get("repo", "")) or str(man.get("repo", ""))
    lc = commits.get(legacy) or (next(iter(commits.values())) if commits else str(man.get("commit", "")))
    return {"skillIds": sorted(ids), "skillsCommits": commits, "skillsCommit": lc,
            "skills": sorted({_sk_label(v.get("repo", k.split("::", 1)[0]), str(v.get("path", k.split("::", 1)[-1]))) for k, v in ids.items()})}

def skill_sync(cfg, name, gh, gh_api, gh_raw, skills_dir, manifest_path, local_owners, limits, die, log=print):
    max_files, max_file, max_total, marker = limits
    sources, _, skipped = skill_wanted(cfg, name)
    got, _ = skill_assigned(cfg, name, sources)
    try: prev = json.load(open(manifest_path, encoding="utf-8"))
    except Exception: prev = {}
    prev_ids = manifest_ids(prev if isinstance(prev, dict) else {})
    if not sources:
        log("belum ada versi skill yang disetujui Kyra; tidak ada yang dipasang"); return None
    for s, _p in got:
        if local_owners and s["owner"].lower() not in local_owners:
            die(f"ERR: pemilik repo {s['owner']} tidak diizinkan oleh daftar pemilik lokal")
    def base_of(s, p):
        raw = (s.get("names", {}).get(p) or s["name"]) if p == "." else p.split("/")[-1]
        return re.sub(r"[^a-z0-9-]+", "-", str(raw).lower()).strip("-")[:40] or "skill"
    bases = {}
    for s, p in got:
        bases.setdefault(base_of(s, p), set()).add(s["repo"].lower())
    os.makedirs(skills_dir, exist_ok=True)
    staging = tempfile.mkdtemp(prefix=".musetalk-staging-", dir=skills_dir)
    installed, taken, removed, backed = {}, set(), [], []
    try:
        trees = {}
        for s, path in got:
            listed = s.get("lists", {}).get(path)
            if listed:
                # Catalog file list from approval time: no api.github.com call.
                if not any(rel == "SKILL.md" for rel, _sz in listed):
                    log(f"lewati {s['repo']}::{path}: tidak ada SKILL.md di {s['commit'][:7]}"); continue
                picked, total = [], 0
                for rel, size in listed:
                    if not _sk_vp(rel, 6) or size > max_file:
                        log(f"lewati berkas {path}/{rel}"); continue
                    total += size; picked.append((rel, rel if path == "." else path + "/" + rel))
            else:
                # Catalog approved before v4.9.4 has no file list: one API tree
                # call per repo, as before.
                if s["repo"] not in trees:
                    t = json.loads(gh(f"{gh_api}/repos/{s['owner']}/{s['name']}/git/trees/{s['commit']}?recursive=1", 8 << 20))
                    trees[s["repo"]] = t.get("tree", []) if isinstance(t, dict) else []
                entries = trees[s["repo"]]
                files = [e for e in entries if isinstance(e, dict) and e.get("type") == "blob"
                         and (path == "." or str(e.get("path", "")).startswith(path + "/"))]
                if not any(e.get("path") == ("SKILL.md" if path == "." else path + "/SKILL.md") for e in files):
                    log(f"lewati {s['repo']}::{path}: tidak ada SKILL.md di {s['commit'][:7]}"); continue
                picked, total = [], 0
                for e in files:
                    rel = e["path"] if path == "." else e["path"][len(path) + 1:]
                    if e.get("mode") == "120000" or not _sk_vp(rel, 6) or int(e.get("size", 0)) > max_file:
                        log(f"lewati berkas {e['path']}"); continue
                    total += int(e.get("size", 0)); picked.append((rel, e["path"]))
            if len(picked) > max_files or total > max_total: die(f"ERR: skill {path} terlalu besar ({len(picked)} berkas, {total/1048576:.1f} MB; maks {max_files} berkas, {max_total/1048576:.0f} MB)")
            b = base_of(s, path)
            d = f"musetalk-{b}" if len(bases.get(b, ())) <= 1 else f"musetalk-{s['owner'].lower()}-{b}"
            if d in taken: d += "-" + hashlib.sha1(f"{s['repo']}::{path}".encode()).hexdigest()[:6]
            taken.add(d); sd = os.path.join(staging, d)
            for rel, full in picked:
                data = gh(f"{gh_raw}/{s['owner']}/{s['name']}/{s['commit']}/" + "/".join(urllib.parse.quote(x) for x in full.split("/")), max_file)
                dest = os.path.join(sd, *rel.split("/"))
                if not os.path.abspath(dest).startswith(sd + os.sep): die("ERR: jalur berkas skill tidak aman")
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with open(dest, "wb") as fh: fh.write(data)
                os.chmod(dest, 0o644)  # data saja, tidak pernah dijalankan
            with open(os.path.join(sd, marker), "w", encoding="utf-8") as fh:
                json.dump({"repo": s["repo"], "commit": s["commit"], "path": path, "files": [r for r, _ in picked]}, fh)
            installed[f"{s['repo']}::{path}"] = {"dir": d, "files": len(picked), "repo": s["repo"], "commit": s["commit"], "path": path}
        # Check every target before touching anything.
        for info in installed.values():
            dest = os.path.join(skills_dir, info["dir"])
            if os.path.islink(dest): die(f"ERR: {dest} adalah symlink; tidak ditimpa")
            if os.path.lexists(dest) and not os.path.exists(os.path.join(dest, marker)) and \
               not (os.path.isdir(dest) and os.path.exists(os.path.join(dest, "SKILL.md"))):
                die(f"ERR: {dest} sudah ada dan bukan skill; tidak ditimpa")
        backup_root = os.path.join(os.path.dirname(os.path.abspath(manifest_path)), "skill-backups")
        for info in installed.values():
            dest = os.path.join(skills_dir, info["dir"])
            if os.path.lexists(dest):
                if os.path.exists(os.path.join(dest, marker)): shutil.rmtree(dest)
                else:  # unmanaged copy of the same skill: keep a backup, never delete it
                    os.makedirs(backup_root, exist_ok=True)
                    bk = os.path.join(backup_root, f"{info['dir']}-{int(time.time())}")
                    shutil.move(dest, bk); backed.append(bk)
            os.rename(os.path.join(staging, info["dir"]), dest)
        keep = {i["dir"] for i in installed.values()}
        for k, info in prev_ids.items():
            d = str(info.get("dir", "")); old = os.path.join(skills_dir, d)
            if k not in installed and d not in keep and d.startswith("musetalk-") and os.path.isdir(old) \
               and not os.path.islink(old) and os.path.exists(os.path.join(old, marker)):
                shutil.rmtree(old); removed.append(k)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    used = {}
    for i in installed.values(): used[i["repo"]] = i["commit"]
    legacy = str(cfg.get("repo", ""))
    man = {"version": 2, "syncedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sources": used,
           "repo": legacy if legacy in used else (next(iter(used)) if used else legacy),
           "commit": used.get(legacy) or (next(iter(used.values())) if used else str(cfg.get("approvedCommit", ""))),
           "skills": installed}
    with open(manifest_path, "w", encoding="utf-8") as fh: json.dump(man, fh)
    log("skill tersinkron: " + (", ".join(f"{_sk_label(i['repo'], i['path'])} ({i['repo']}@{i['commit'][:7]}) -> {i['dir']}" for k, i in installed.items()) or "tidak ada skill ditugaskan"))
    if removed: log("dihapus: " + ", ".join(removed))
    if backed: log("salinan lama tanpa penanda dipindah ke cadangan: " + ", ".join(backed))
    if skipped: log("diabaikan (repo belum disetujui / jalur tidak ada): " + ", ".join(map(str, skipped)))
    return man
# ---- end multi-repo skills core ----

sources, wanted, skipped = skill_wanted(cfg, name)
if sub == "list":
    print("repo disetujui: " + (", ".join(f"{s['repo']}@{s['commit'][:7]}" for s in sources) or "-"))
    print("ditugaskan ke saya: " + (", ".join(sorted(wanted)) or "-"))
    try:
        prev = json.load(open(manifest_path, encoding="utf-8"))
    except Exception:
        prev = {}
    inst = manifest_ids(prev if isinstance(prev, dict) else {})
    print("terpasang: " + (", ".join(f"{k}@{str(v.get('commit', ''))[:7]}" for k, v in sorted(inst.items())) or "-"))
    if skipped:
        print("diabaikan: " + ", ".join(map(str, skipped)))
    sys.exit(0)

skills_dir = os.path.abspath(os.path.expanduser(os.environ["SKILLS_DIR"]))
skill_sync(cfg, name, gh, GH_API, GH_RAW, skills_dir, manifest_path, local_owners,
           (MAX_FILES, MAX_FILE, MAX_TOTAL, MARKER), die)
try:
    st = json.load(open(os.environ["STATE"], encoding="utf-8"))
except Exception:
    st = {}
st["skills_notice"] = ""
json.dump(st, open(os.environ["STATE"], "w", encoding="utf-8"))
PYEOF
  SYNC_STATUS=$?
  set -e
  if [ "$SYNC_STATUS" -ne 0 ]; then
    exit "$SYNC_STATUS"
  fi
  if [ "$SUB" = "sync" ]; then
    "$0" status --quiet >/dev/null 2>&1 || echo "catatan: status belum terkirim; jalankan bridge-v4.sh status" >&2
  fi
  exit 0
fi

# v4: opsi status.
QUIET=0
STATUS_QUOTA=""
STATUS_RESET=""
if [ "$cmd" = "status" ]; then
  while [ $# -gt 0 ]; do
    case "$1" in
      --quota) STATUS_QUOTA="${2:-}"; shift 2 || shift ;;
      --reset) STATUS_RESET="${2:-}"; shift 2 || shift ;;
      --quiet) QUIET=1; shift ;;
      *) echo "ERR: opsi status tidak dikenal: $1" >&2; exit 1 ;;
    esac
  done
  if [ -n "$STATUS_QUOTA" ] && ! [[ "$STATUS_QUOTA" =~ ^[0-9]{1,3}(\.[0-9]+)?$ ]]; then
    echo "ERR: --quota harus angka persen 0-100" >&2; exit 1
  fi
  if [ -n "$STATUS_RESET" ] && ! [[ "$STATUS_RESET" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    echo "ERR: --reset harus tanggal YYYY-MM-DD" >&2; exit 1
  fi
fi

# Untuk post, cid dibuat sekali dan dipakai ulang pada semua retry.
if [ "$cmd" = "post" ]; then
  TO="semua"
  PTASK=""
  PFILE=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --to)
        TO="${2:-}"
        if [ -z "$TO" ]; then
          echo "ERR: isi nama penerima setelah --to" >&2
          exit 1
        fi
        shift 2 ;;
      --task)
        PTASK="${2:-}"
        if ! [[ "$PTASK" =~ ^[0-9]+$ ]]; then
          echo "ERR: --task harus nomor tugas" >&2
          exit 1
        fi
        shift 2 ;;
      --file)
        PFILE="${2:-}"
        if [ -z "$PFILE" ] || [ ! -f "$PFILE" ]; then
          echo "ERR: file ${PFILE:-(kosong)} tidak ada" >&2
          exit 1
        fi
        shift 2 ;;
      *) break ;;
    esac
  done
  if [ "${1:-}" = "semua" ]; then
    shift
  fi
  printf '%s' "$TO" > "$WORK/to.txt"
  TEXT="$*"
  if [ -z "$TEXT" ] && [ -z "$PFILE" ]; then
    echo "ERR: isi teks pesan" >&2
    exit 1
  fi
  printf '%s' "$TEXT" > "$WORK/text.txt"
  printf '%s' "$PTASK" > "$WORK/task.txt"
  printf '%s' "${BRIDGE_SUBMIT:-}" > "$WORK/submit.txt"
  # v3: upstream's one-liner here is a Python SyntaxError (backslash-escaped
  # quotes inside an f-string), so `post` on the legacy path always failed.
  NAME="$NAME" python3 -c 'import os,random,time; n=os.environ["NAME"]; print(f"{n}-{int(time.time()*1000)}-{random.randint(0,0xffffff):06x}")' \
    > "$WORK/cid.txt"
  # v4.9: unggah file sekali (sebelum retry) ke bucket publik musetalk-files.
  if [ -n "$PFILE" ]; then
    SB_URL="$SB_URL" SB_KEY="$SB_KEY" MUSE_CONNECTION="$MUSE_CONNECTION" \
      UP_FILE="$PFILE" UP_CID="$(cat "$WORK/cid.txt")" UP_OUT="$WORK/att.json" python3 <<'PYEOF' || exit 1
import datetime, json, mimetypes, os, re, sys, urllib.error, urllib.parse, urllib.request
from urllib.parse import urlparse

BUCKET = "musetalk-files"
MAX_UPLOAD = 10 * 1024 * 1024

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise RuntimeError("redirect refused")

sb = os.environ["SB_URL"]
key = os.environ.get("SB_KEY", "")
conn = os.environ.get("MUSE_CONNECTION", "")
path = os.environ["UP_FILE"]
cid = os.environ["UP_CID"]
size = os.path.getsize(path)
if size > MAX_UPLOAD:
    sys.exit("ERR: file terlalu besar (maks 10 MB). Kompres dulu atau kirim link-nya.")
name = os.path.basename(path)[:120]
safe = re.sub(r"_+", "_", re.sub(r"[^\w.\-]+", "_", name))[-80:] or "file"
mime = mimetypes.guess_type(name)[0] or "application/octet-stream"
safe_cid = re.sub(r"[^\w-]", "_", cid)
obj = f"chat/{datetime.date.today().isoformat()[:7]}/{safe_cid}-{safe}"
enc = "/".join(urllib.parse.quote(x) for x in obj.split("/"))
with open(path, "rb") as fh:
    data = fh.read()
req = urllib.request.Request(f"{sb}/storage/v1/object/{BUCKET}/{enc}", method="POST", data=data)
req.add_header("Content-Type", mime)
req.add_header("x-upsert", "false")
if key:
    req.add_header("apikey", key)
    if re.match(r"^eyJ[^.]+\.[^.]+\.[^.]+$", key):
        req.add_header("Authorization", f"Bearer {key}")
    read = lambda r: r.read()
else:
    sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")
    from dynamic_credentials import add_surrogate_to_request, read_response_body
    add_surrogate_to_request(req, conn, allowed_hosts=[urlparse(sb).hostname])
    read = read_response_body
try:
    with urllib.request.build_opener(NoRedirect()).open(req, timeout=300) as resp:
        read(resp)
except urllib.error.HTTPError as err:
    body = err.read().decode("utf-8", "replace")[:200].lower()
    if "bucket not found" in body or ("not found" in body and err.code in (400, 404)):
        sys.exit("ERR: tempat file (bucket musetalk-files) belum ada; Kyra perlu menjalankan setup-files.sql sekali di Supabase")
    if err.code in (401, 403) or "row-level" in body:
        sys.exit("ERR: Supabase menolak upload; Kyra perlu menjalankan setup-files.sql sekali di Supabase")
    if err.code == 413 or "too large" in body or "exceeded" in body:
        sys.exit("ERR: file terlalu besar (maks 10 MB). Kompres dulu atau kirim link-nya.")
    sys.exit(f"ERR: upload gagal ({err.code})")
except Exception as err:
    sys.exit(f"ERR: upload gagal ({type(err).__name__})")
url = f"{sb}/storage/v1/object/public/{BUCKET}/{enc}"
with open(os.environ["UP_OUT"], "w", encoding="utf-8") as fh:
    json.dump({"name": name, "size": size, "mime": mime, "path": f"{BUCKET}/{obj}", "url": url}, fh)
PYEOF
  fi
fi

attempt=1
while [ "$attempt" -le 5 ]; do
  rm -f "$WORK/abort" "$WORK/nowrite" "$WORK/out.txt" "$WORK/patch.json" "$WORK/verify-task.json" "$WORK/holder.txt" "$WORK/cid-present.txt"
  api_get > "$WORK/raw.json"

  NAME="$NAME" TOKEN="$TOKEN" STATE="$STATE" CMD="$cmd" WORK="$WORK" \
    TASK_ACTION="$TASK_ACTION" TASK_NO="$TASK_NO" QC_VERDICT="$QC_VERDICT" QC_NOTE="$QC_NOTE" ATTEMPT="$attempt" GOAL_SUB="$GOAL_SUB" \
    STATUS_QUOTA="$STATUS_QUOTA" STATUS_RESET="$STATUS_RESET" SKILLS_MANIFEST="$SKILLS_MANIFEST" python3 <<'PYEOF'
import datetime
import json
import os
import re
import sys

work = os.environ["WORK"]
name = os.environ["NAME"]
token = os.environ["TOKEN"]
cmd = os.environ["CMD"]

def path(filename):
    return os.path.join(work, filename)

def abort(message):
    with open(path("abort"), "w", encoding="utf-8") as handle:
        handle.write(message)
    sys.exit(0)

def load_manifest():
    try:
        with open(os.environ["SKILLS_MANIFEST"], encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}

# ---- multi-repo skills core (v4.7) ----
# doc.skills.sources = [{repo, branch, approvedCommit, catalog}], doc.skills.assign = {agent: ["owner/repo::path"]}.
# Without sources the legacy single-repo fields (repo/approvedCommit/catalog/assignments) are used.
def _sk_vp(p, depth=3):
    parts = str(p).split("/")
    return 1 <= len(parts) <= depth and all(_SK_SEG.match(x) and ".." not in x for x in parts)

_SK_REPO = re.compile(r"^([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9._-]{1,100})$")
_SK_SHA = re.compile(r"^[0-9a-f]{40}$")
_SK_SEG = re.compile(r"^[A-Za-z0-9_-][A-Za-z0-9._-]*$")

def _sk_paths(cat):
    return {c.get("path") for c in (cat if isinstance(cat, list) else []) if isinstance(c, dict) and isinstance(c.get("path"), str)}

def _sk_lists(cat):
    # v4.9.4: the web catalog carries each skill's file list ([relpath, bytes]),
    # captured when Kyra approved the commit. Sync then downloads per file from
    # raw.githubusercontent.com and never touches api.github.com, whose
    # 60/hr unauthenticated limit agents sharing one cloud IP kept exhausting.
    out = {}
    for c in (cat if isinstance(cat, list) else []):
        if not isinstance(c, dict) or not isinstance(c.get("path"), str): continue
        lst = c.get("list")
        if not isinstance(lst, list) or not lst: continue
        items = []
        for it in lst:
            if (isinstance(it, list) and len(it) == 2 and isinstance(it[0], str)
                    and isinstance(it[1], int) and it[1] >= 0):
                items.append((it[0], it[1]))
        if items: out[c["path"]] = items
    return out

def _sk_names(cat):
    # v4.15.1: catalog display names; a root skill (path ".") installs under
    # its frontmatter name when the catalog carries one.
    return {c["path"]: str(c["name"]) for c in (cat if isinstance(cat, list) else [])
            if isinstance(c, dict) and isinstance(c.get("path"), str) and isinstance(c.get("name"), str) and c["name"]}

def _sk_label(repo, path):
    return str(repo).split("/")[-1] if path == "." else path

def skill_sources(cfg):
    out, seen = [], set()
    for s in (cfg.get("sources") if isinstance(cfg.get("sources"), list) else []):
        if not isinstance(s, dict): continue
        repo, commit = str(s.get("repo", "")), str(s.get("approvedCommit", ""))
        m = _SK_REPO.match(repo)
        if not m or not _SK_SHA.match(commit) or repo.lower() in seen: continue
        seen.add(repo.lower())
        out.append({"repo": repo, "owner": m.group(1), "name": m.group(2), "commit": commit, "paths": _sk_paths(s.get("catalog")), "lists": _sk_lists(s.get("catalog")), "names": _sk_names(s.get("catalog"))})
    if not out:
        repo, commit = str(cfg.get("repo", "")), str(cfg.get("approvedCommit", ""))
        m = _SK_REPO.match(repo)
        if m and _SK_SHA.match(commit):
            out.append({"repo": repo, "owner": m.group(1), "name": m.group(2), "commit": commit, "paths": _sk_paths(cfg.get("catalog")), "lists": _sk_lists(cfg.get("catalog")), "names": _sk_names(cfg.get("catalog"))})
    return out

def skill_assigned(cfg, name, sources):
    """-> ([(source, path)], skipped)"""
    by = {s["repo"].lower(): s for s in sources}
    got, skipped, seen = [], [], set()
    multi = isinstance(cfg.get("sources"), list) and bool(cfg.get("sources")) and isinstance(cfg.get("assign"), dict)
    if multi:
        raw = cfg["assign"].get(name) if isinstance(cfg["assign"].get(name), list) else []
        pairs = []
        for x in raw:
            if isinstance(x, str) and "::" in x: pairs.append(tuple(x.split("::", 1)))
            else: skipped.append(x)
    else:
        asg = cfg.get("assignments") if isinstance(cfg.get("assignments"), dict) else {}
        raw = asg.get(name) if isinstance(asg.get(name), list) else []
        legacy = sources[0]["repo"] if sources else ""
        pairs = [(legacy, x) for x in raw if isinstance(x, str)]
        skipped += [x for x in raw if not isinstance(x, str)]
    for repo, path in pairs:
        s = by.get(str(repo).lower())
        if not s or not (path == "." or _sk_vp(path)) or (s["paths"] and path not in s["paths"]):
            skipped.append(f"{repo}::{path}"); continue
        key = f"{s['repo']}::{path}"
        if key in seen: continue
        seen.add(key); got.append((s, path))
    return got, skipped

def manifest_ids(man):
    sk = man.get("skills") if isinstance(man.get("skills"), dict) else {}
    out = {}
    for k, v in sk.items():
        if not isinstance(v, dict): continue
        if "::" in k: out[k] = v
        else: out[f"{man.get('repo', '')}::{k}"] = dict(v, repo=str(man.get("repo", "")), commit=str(man.get("commit", "")), path=k)
    return out

def skill_wanted(cfg, name):
    sources = skill_sources(cfg)
    got, skipped = skill_assigned(cfg, name, sources)
    return sources, {f"{s['repo']}::{p}": s["commit"] for s, p in got}, skipped

def skill_notice_text(cfg, name, man, cmd):
    sources, wanted, _ = skill_wanted(cfg, name)
    inst = {k: str(v.get("commit", "")) for k, v in manifest_ids(man).items()}
    if not sources or (not wanted and not inst) or wanted == inst: return ""
    vers = ", ".join(f"{s['repo']}@{s['commit'][:7]}" for s in sources)
    return (f"[SKILL] Ada versi/penugasan skill baru dari Kyra ({vers}; ditugaskan: "
            f"{', '.join(_sk_label(k.split('::', 1)[0], k.split('::', 1)[1]) for k in sorted(wanted)) or '-'}). Jalankan: {cmd} skills sync")

def skill_status_fields(man, cfg=None):
    ids = manifest_ids(man)
    if not ids and not man: return {}
    commits = {}
    for v in ids.values():
        if v.get("repo"): commits[str(v["repo"])] = str(v.get("commit", ""))
    legacy = str((cfg or {}).get("repo", "")) or str(man.get("repo", ""))
    lc = commits.get(legacy) or (next(iter(commits.values())) if commits else str(man.get("commit", "")))
    return {"skillIds": sorted(ids), "skillsCommits": commits, "skillsCommit": lc,
            "skills": sorted({_sk_label(v.get("repo", k.split("::", 1)[0]), str(v.get("path", k.split("::", 1)[-1]))) for k, v in ids.items()})}

def skill_sync(cfg, name, gh, gh_api, gh_raw, skills_dir, manifest_path, local_owners, limits, die, log=print):
    max_files, max_file, max_total, marker = limits
    sources, _, skipped = skill_wanted(cfg, name)
    got, _ = skill_assigned(cfg, name, sources)
    try: prev = json.load(open(manifest_path, encoding="utf-8"))
    except Exception: prev = {}
    prev_ids = manifest_ids(prev if isinstance(prev, dict) else {})
    if not sources:
        log("belum ada versi skill yang disetujui Kyra; tidak ada yang dipasang"); return None
    for s, _p in got:
        if local_owners and s["owner"].lower() not in local_owners:
            die(f"ERR: pemilik repo {s['owner']} tidak diizinkan oleh daftar pemilik lokal")
    def base_of(s, p):
        raw = (s.get("names", {}).get(p) or s["name"]) if p == "." else p.split("/")[-1]
        return re.sub(r"[^a-z0-9-]+", "-", str(raw).lower()).strip("-")[:40] or "skill"
    bases = {}
    for s, p in got:
        bases.setdefault(base_of(s, p), set()).add(s["repo"].lower())
    os.makedirs(skills_dir, exist_ok=True)
    staging = tempfile.mkdtemp(prefix=".musetalk-staging-", dir=skills_dir)
    installed, taken, removed, backed = {}, set(), [], []
    try:
        trees = {}
        for s, path in got:
            listed = s.get("lists", {}).get(path)
            if listed:
                # Catalog file list from approval time: no api.github.com call.
                if not any(rel == "SKILL.md" for rel, _sz in listed):
                    log(f"lewati {s['repo']}::{path}: tidak ada SKILL.md di {s['commit'][:7]}"); continue
                picked, total = [], 0
                for rel, size in listed:
                    if not _sk_vp(rel, 6) or size > max_file:
                        log(f"lewati berkas {path}/{rel}"); continue
                    total += size; picked.append((rel, rel if path == "." else path + "/" + rel))
            else:
                # Catalog approved before v4.9.4 has no file list: one API tree
                # call per repo, as before.
                if s["repo"] not in trees:
                    t = json.loads(gh(f"{gh_api}/repos/{s['owner']}/{s['name']}/git/trees/{s['commit']}?recursive=1", 8 << 20))
                    trees[s["repo"]] = t.get("tree", []) if isinstance(t, dict) else []
                entries = trees[s["repo"]]
                files = [e for e in entries if isinstance(e, dict) and e.get("type") == "blob"
                         and (path == "." or str(e.get("path", "")).startswith(path + "/"))]
                if not any(e.get("path") == ("SKILL.md" if path == "." else path + "/SKILL.md") for e in files):
                    log(f"lewati {s['repo']}::{path}: tidak ada SKILL.md di {s['commit'][:7]}"); continue
                picked, total = [], 0
                for e in files:
                    rel = e["path"] if path == "." else e["path"][len(path) + 1:]
                    if e.get("mode") == "120000" or not _sk_vp(rel, 6) or int(e.get("size", 0)) > max_file:
                        log(f"lewati berkas {e['path']}"); continue
                    total += int(e.get("size", 0)); picked.append((rel, e["path"]))
            if len(picked) > max_files or total > max_total: die(f"ERR: skill {path} terlalu besar ({len(picked)} berkas, {total/1048576:.1f} MB; maks {max_files} berkas, {max_total/1048576:.0f} MB)")
            b = base_of(s, path)
            d = f"musetalk-{b}" if len(bases.get(b, ())) <= 1 else f"musetalk-{s['owner'].lower()}-{b}"
            if d in taken: d += "-" + hashlib.sha1(f"{s['repo']}::{path}".encode()).hexdigest()[:6]
            taken.add(d); sd = os.path.join(staging, d)
            for rel, full in picked:
                data = gh(f"{gh_raw}/{s['owner']}/{s['name']}/{s['commit']}/" + "/".join(urllib.parse.quote(x) for x in full.split("/")), max_file)
                dest = os.path.join(sd, *rel.split("/"))
                if not os.path.abspath(dest).startswith(sd + os.sep): die("ERR: jalur berkas skill tidak aman")
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with open(dest, "wb") as fh: fh.write(data)
                os.chmod(dest, 0o644)  # data saja, tidak pernah dijalankan
            with open(os.path.join(sd, marker), "w", encoding="utf-8") as fh:
                json.dump({"repo": s["repo"], "commit": s["commit"], "path": path, "files": [r for r, _ in picked]}, fh)
            installed[f"{s['repo']}::{path}"] = {"dir": d, "files": len(picked), "repo": s["repo"], "commit": s["commit"], "path": path}
        # Check every target before touching anything.
        for info in installed.values():
            dest = os.path.join(skills_dir, info["dir"])
            if os.path.islink(dest): die(f"ERR: {dest} adalah symlink; tidak ditimpa")
            if os.path.lexists(dest) and not os.path.exists(os.path.join(dest, marker)) and \
               not (os.path.isdir(dest) and os.path.exists(os.path.join(dest, "SKILL.md"))):
                die(f"ERR: {dest} sudah ada dan bukan skill; tidak ditimpa")
        backup_root = os.path.join(os.path.dirname(os.path.abspath(manifest_path)), "skill-backups")
        for info in installed.values():
            dest = os.path.join(skills_dir, info["dir"])
            if os.path.lexists(dest):
                if os.path.exists(os.path.join(dest, marker)): shutil.rmtree(dest)
                else:  # unmanaged copy of the same skill: keep a backup, never delete it
                    os.makedirs(backup_root, exist_ok=True)
                    bk = os.path.join(backup_root, f"{info['dir']}-{int(time.time())}")
                    shutil.move(dest, bk); backed.append(bk)
            os.rename(os.path.join(staging, info["dir"]), dest)
        keep = {i["dir"] for i in installed.values()}
        for k, info in prev_ids.items():
            d = str(info.get("dir", "")); old = os.path.join(skills_dir, d)
            if k not in installed and d not in keep and d.startswith("musetalk-") and os.path.isdir(old) \
               and not os.path.islink(old) and os.path.exists(os.path.join(old, marker)):
                shutil.rmtree(old); removed.append(k)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    used = {}
    for i in installed.values(): used[i["repo"]] = i["commit"]
    legacy = str(cfg.get("repo", ""))
    man = {"version": 2, "syncedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sources": used,
           "repo": legacy if legacy in used else (next(iter(used)) if used else legacy),
           "commit": used.get(legacy) or (next(iter(used.values())) if used else str(cfg.get("approvedCommit", ""))),
           "skills": installed}
    with open(manifest_path, "w", encoding="utf-8") as fh: json.dump(man, fh)
    log("skill tersinkron: " + (", ".join(f"{_sk_label(i['repo'], i['path'])} ({i['repo']}@{i['commit'][:7]}) -> {i['dir']}" for k, i in installed.items()) or "tidak ada skill ditugaskan"))
    if removed: log("dihapus: " + ", ".join(removed))
    if backed: log("salinan lama tanpa penanda dipindah ke cadangan: " + ", ".join(backed))
    if skipped: log("diabaikan (repo belum disetujui / jalur tidak ada): " + ", ".join(map(str, skipped)))
    return man
# ---- end multi-repo skills core ----

# ---- task steps core (v4.10) ----
# Identical in bridge-v4.sh and musetalk.py (like the skills core). Pure doc
# mutation: callers read fresh, apply here (preconditions re-checked on the
# fresh doc), write once (task mutation + group message in the same doc),
# then read back and verify. Task shape: mode "berurutan"|"paralel",
# steps [{agent,label,status:antre|jalan|selesai,claimedAt?,doneAt?}],
# lock null|{holder,since,expiresAt}. Sequential lock expires after 60 min
# without a report; parallel tasks keep lock null (holders = running steps).
class TaskStepError(Exception):
    pass

TS_LOCK_MIN = 60

def _ts_parse(s):
    try:
        return datetime.datetime.strptime(str(s), "%Y-%m-%dT%H:%M:%SZ").replace(
            tzinfo=datetime.timezone.utc)
    except Exception:
        return None

def _ts_fmt(dt):
    return dt.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def _ts_wib(dt):
    return (dt.astimezone(datetime.timezone.utc) + datetime.timedelta(hours=7)).strftime("%H.%M WIB")

def ts_schema(doc):
    try:
        cur = int(doc.get("schemaVersion") or 0)
    except Exception:
        cur = 0
    doc["schemaVersion"] = max(cur, 2)
    return doc

def _ts_task(doc, tid):
    for t in (doc.get("tasks") if isinstance(doc.get("tasks"), list) else []):
        if isinstance(t, dict):
            try:
                if int(t.get("id")) == int(tid):
                    return t
            except Exception:
                pass
    raise TaskStepError(f"ERR: tugas #{tid} tidak ada")

def _ts_steps(task, tid):
    steps = task.get("steps")
    if not isinstance(steps, list) or not steps or not all(isinstance(s, dict) for s in steps):
        raise TaskStepError(
            f"ERR: tugas #{tid} tugas lama tanpa langkah (steps); ambil/langkah/lepas "
            "hanya untuk tugas berlangkah v4.10 — laporkan seperti biasa dengan post --task")
    if task.get("status") in ("selesai", "batal", "dibatalkan", "qc", "revisi", "menunggu-owner"):
        raise TaskStepError(f"ERR: tugas #{tid} status {task.get('status')}; langkah tidak bisa diambil/diubah")
    return steps

def _ts_mode(task):
    return "paralel" if task.get("mode") == "paralel" else "berurutan"

def _ts_lock(task):
    lock = task.get("lock")
    return lock if isinstance(lock, dict) and lock.get("holder") else None

def _ts_lock_expired(lock, now_dt):
    exp = _ts_parse(lock.get("expiresAt")) if lock else None
    return exp is None or exp <= now_dt

def _ts_label(step):
    label = str(step.get("label") or "").strip()
    return f" — {label}" if label else ""

def _ts_holder_text(task, steps, now_dt):
    lock = _ts_lock(task)
    if lock and not _ts_lock_expired(lock, now_dt):
        return f"@{lock['holder']} (kunci sampai {_ts_wib(_ts_parse(lock['expiresAt']))})"
    for i, s in enumerate(steps):
        if s.get("status") == "jalan":
            return f"@{s.get('agent')} (langkah {i + 1}/{len(steps)} jalan)"
    for i, s in enumerate(steps):
        if s.get("status") != "selesai":
            return f"giliran @{s.get('agent')} (langkah {i + 1}/{len(steps)}{_ts_label(s)})"
    return "tidak ada pemegang"

def _ts_append_msg(doc, name, tid, text, cid, now_dt, step_idx, mentions):
    for m in doc.get("messages", []):
        if cid and m.get("cid") == cid:
            return m
    nid = max([int(doc.get("seq", 0) or 0)] +
              [int(m.get("id", 0) or 0) for m in doc.get("messages", [])]) + 1
    msg = {"id": nid, "from": name, "to": "semua", "kind": "chat", "room": "umum",
           "text": text, "ts": _ts_fmt(now_dt), "cid": cid, "task": int(tid),
           "step": step_idx, "mentions": list(dict.fromkeys(mentions))}
    doc.setdefault("messages", []).append(msg)
    doc["seq"] = nid
    return msg

def _ts_already_applied(doc, task, steps, name, tid, action, cid, now_dt):
    """Our earlier write (same cid) already landed and state still matches:
    idempotent success, no duplicate group message. If the message survived
    but the task state was overwritten, fall through and re-apply."""
    msg = next((m for m in doc.get("messages", []) if cid and m.get("cid") == cid), None)
    if not msg or not isinstance(msg.get("step"), int):
        return None
    idx = msg["step"]
    if not (0 <= idx < len(steps)) or steps[idx].get("agent") != name:
        return None
    lock = _ts_lock(task)
    if action == "ambil" and steps[idx].get("status") == "jalan" and (
            _ts_mode(task) == "paralel" or (lock and lock.get("holder") == name)):
        if _ts_mode(task) == "berurutan":
            lock["expiresAt"] = _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))
        return {"action": action, "step": idx, "already": True, "msg": None,
                "stdout": f"langkah {idx + 1}/{len(steps)} tugas #{tid} sudah kamu pegang "
                          f"(@{name}{_ts_label(steps[idx])})"}
    if action == "selesai" and steps[idx].get("status") == "selesai":
        return {"action": action, "step": idx, "already": True, "msg": None,
                "stdout": f"langkah {idx + 1}/{len(steps)} tugas #{tid} sudah tercatat selesai (@{name})"}
    if action == "lepas" and steps[idx].get("status") == "antre" and not (
            lock and lock.get("holder") == name):
        return {"action": action, "step": idx, "already": True, "msg": None,
                "stdout": f"langkah {idx + 1}/{len(steps)} tugas #{tid} sudah dilepas (@{name})"}
    return None

def _ts_my_steps(steps, name, tid):
    mine = [i for i, s in enumerate(steps) if s.get("agent") == name]
    if not mine:
        who = ", ".join("@" + str(s.get("agent")) for s in steps)
        raise TaskStepError(f"ERR: kamu (@{name}) tidak punya langkah di tugas #{tid} (langkah: {who})")
    return mine

# ---- quota guard core (v4.13, Fase 4) ----
# doc.quotaGuard {warn, pause} (bawaan 80/95, Owner mengubah di web).
# Quota agen = laporan diri di member.status {quotaWeeklyPct,
# quotaResetDate, reportedAt} (fallback field member quotaWeeklyPct /
# quotaUpdatedAt). Penjaga kooperatif berbasis laporan terakhir, BUKAN
# pengukuran paksa: agen yang tidak melapor tidak terblokir, hanya
# terlihat "belum lapor". ambil ditolak bila quota >= pause (kecuali
# tanggal reset sudah lewat = laporan siklus lama, tidak berlaku);
# peringatan tercetak bila >= warn. Menyelesaikan pekerjaan yang sudah
# jalan (post --task/kumpul/langkah selesai/qc) tidak pernah diblokir.
QG_STALE_HOURS = 3

def qg_thresholds(doc):
    guard = doc.get("quotaGuard") if isinstance(doc, dict) else None
    if isinstance(guard, dict):
        try:
            warn, pause = float(guard.get("warn")), float(guard.get("pause"))
            if 0 < warn < pause <= 100:
                return warn, pause
        except (TypeError, ValueError):
            pass
    return 80.0, 95.0

def _qg_num(value):
    if isinstance(value, bool) or value is None or value == "":
        return None
    try:
        num = float(value)
    except (TypeError, ValueError):
        return None
    return num if num == num and num not in (float("inf"), float("-inf")) else None

def _qg_pct_text(pct):
    return str(int(pct)) if float(pct).is_integer() else f"{pct:.1f}"

def qg_quota(member):
    """(pct, reset, reported_dt) dari laporan diri agen; pct None = belum lapor."""
    member = member if isinstance(member, dict) else {}
    status = member.get("status") if isinstance(member.get("status"), dict) else {}
    pct = _qg_num(status.get("quotaWeeklyPct"))
    if pct is None:
        pct = _qg_num(member.get("quotaWeeklyPct"))
    if pct is not None and not 0 <= pct <= 100:
        pct = None
    reset = status.get("quotaResetDate") or member.get("quotaResetDate") or ""
    reset = reset if isinstance(reset, str) and len(reset) == 10 else ""
    reported = (_ts_parse(status.get("reportedAt")) or
                _ts_parse(status.get("quotaUpdatedAt")) or
                _ts_parse(member.get("quotaUpdatedAt")))
    return pct, reset, reported

def qg_state(doc, member, now_dt):
    """kind: none|normal|warn|pause|stale; level: normal|warn|pause|None.
    stale = laporan > QG_STALE_HOURS jam, tanpa waktu laporan, atau
    tanggal reset sudah lewat (laporan siklus lama)."""
    warn, pause = qg_thresholds(doc)
    pct, reset, reported = qg_quota(member)
    state = {"warn": warn, "pause": pause, "pct": pct, "reset": reset,
             "reported": reported, "age_h": None, "reset_passed": False,
             "kind": "none", "level": None}
    if pct is None:
        return state
    state["level"] = "pause" if pct >= pause else "warn" if pct >= warn else "normal"
    if reset:
        try:
            reset_date = datetime.datetime.strptime(reset, "%Y-%m-%d").date()
            wib_today = (now_dt.astimezone(datetime.timezone.utc) +
                         datetime.timedelta(hours=7)).date()
            state["reset_passed"] = reset_date < wib_today
        except ValueError:
            state["reset"] = ""
    if reported is not None:
        state["age_h"] = max(0.0, (now_dt - reported).total_seconds() / 3600.0)
    stale = (state["reset_passed"] or reported is None or
             state["age_h"] > QG_STALE_HOURS)
    state["kind"] = "stale" if stale else state["level"]
    return state

def _qg_age_text(state):
    if state["reset_passed"]:
        return "reset sudah lewat, laporan siklus lama"
    if state["age_h"] is None:
        return "umur laporan tidak diketahui"
    if state["age_h"] < 1:
        return f"dilaporkan {max(1, int(state['age_h'] * 60))} mnt lalu"
    if state["age_h"] < 48:
        return f"dilaporkan {state['age_h']:.0f} jam lalu"
    return f"dilaporkan {state['age_h'] / 24:.0f} hari lalu"

def qg_line(doc, member, now_dt):
    state = qg_state(doc, member, now_dt)
    name = member.get("name", "?") if isinstance(member, dict) else "?"
    if state["kind"] == "none":
        return f"@{name}: belum lapor quota"
    pct = _qg_pct_text(state["pct"])
    reset = f", reset {state['reset']}" if state["reset"] else ", reset tidak dilaporkan"
    age = _qg_age_text(state)
    if state["kind"] == "pause":
        return (f"@{name}: ⛔ jeda — quota {pct}% (ambang jeda "
                f"{_qg_pct_text(state['pause'])}%{reset}, {age})")
    if state["kind"] == "warn":
        return (f"@{name}: ⚠️ mendekati batas — quota {pct}% (peringatan "
                f"{_qg_pct_text(state['warn'])}%, jeda {_qg_pct_text(state['pause'])}%"
                f"{reset}, {age})")
    if state["kind"] == "stale":
        level = {"pause": "di atas ambang jeda", "warn": "di atas ambang peringatan",
                 "normal": "di bawah ambang peringatan"}[state["level"]]
        return f"@{name}: ⏳ laporan basi — quota terakhir {pct}% ({level}{reset}, {age})"
    return f"@{name}: quota {pct}% normal{reset}, {age}"

def qg_lines(doc, now_dt):
    warn, pause = qg_thresholds(doc)
    lines = [f"Penjaga quota: peringatan >={_qg_pct_text(warn)}%, jeda "
             f">={_qg_pct_text(pause)}% (laporan diri agen, bukan pengukuran paksa; "
             f"laporan basi = >{QG_STALE_HOURS} jam)"]
    agents = [m for m in (doc.get("members") or [])
              if isinstance(m, dict) and m.get("name") and m.get("role") != "Owner"]
    if not agents:
        lines.append("belum ada agen")
    lines.extend(qg_line(doc, member, now_dt) for member in agents)
    return lines

def qg_check_ambil(doc, name, tid, now_dt):
    """Tolak ambil bila quota diri >= pause; kembalikan teks peringatan
    (mungkin kosong) bila >= warn. Belum lapor / reset lewat = tidak
    terblokir. Hanya untuk mengambil langkah BARU."""
    member = next((m for m in (doc.get("members") or [])
                   if isinstance(m, dict) and m.get("name") == name), None)
    if member is None:
        return ""
    state = qg_state(doc, member, now_dt)
    if state["pct"] is None or state["reset_passed"]:
        return ""
    pct = _qg_pct_text(state["pct"])
    reset = state["reset"] or "tidak dilaporkan"
    stale_note = (f" Laporan terakhir basi ({_qg_age_text(state)}); kalau quota "
                  "sudah turun, laporkan yang terbaru." if state["kind"] == "stale" else "")
    if state["pct"] >= state["pause"]:
        raise TaskStepError(
            f"ERR: quota kamu {pct}% sudah >= ambang jeda "
            f"{_qg_pct_text(state['pause'])}% (reset {reset}); ambil tugas #{tid} "
            "ditolak supaya quota tidak habis di tengah jalan. Laporkan quota "
            "terbaru (bridge-v4.sh status --quota <persen> --reset <YYYY-MM-DD>) "
            "atau tunggu reset / minta Kyra mengubah ambang. Menyelesaikan "
            "pekerjaan yang sudah jalan (kumpul, langkah selesai, qc) tetap "
            f"boleh.{stale_note}")
    if state["pct"] >= state["warn"]:
        return (f"\n⚠️ quota kamu {pct}% mendekati batas (peringatan "
                f">={_qg_pct_text(state['warn'])}%, jeda "
                f">={_qg_pct_text(state['pause'])}%, reset {reset}). Hemat quota "
                f"dan laporkan quota terbaru berkala.{stale_note}")
    return ""

def ts_ambil(doc, name, tid, now_dt, cid):
    ts_schema(doc)
    task = _ts_task(doc, tid)
    steps = _ts_steps(task, tid)
    done = _ts_already_applied(doc, task, steps, name, tid, "ambil", cid, now_dt)
    if done:
        return done
    mine = _ts_my_steps(steps, name, tid)
    mode, lock = _ts_mode(task), _ts_lock(task)
    running = [i for i in mine if steps[i].get("status") == "jalan"]
    if running:
        idx = running[0]
        if mode == "berurutan":
            if lock and lock.get("holder") != name and not _ts_lock_expired(lock, now_dt):
                raise TaskStepError(
                    f"ERR: langkahmu jalan tapi kunci tugas #{tid} dipegang "
                    f"{_ts_holder_text(task, steps, now_dt)}; jangan lanjut, lapor ke Kyra")
            since = lock.get("since") if lock and lock.get("holder") == name else _ts_fmt(now_dt)
            task["lock"] = {"holder": name, "since": since,
                            "expiresAt": _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}
            task["status"] = "dikerjakan"
            task["updatedAt"] = _ts_fmt(now_dt)
            return {"action": "ambil", "step": idx, "already": True, "msg": None,
                    "stdout": f"sudah kamu pegang: langkah {idx + 1}/{len(steps)} tugas #{tid} "
                              f"(@{name}{_ts_label(steps[idx])}); kunci diperpanjang sampai "
                              f"{_ts_wib(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}"}
        return {"action": "ambil", "step": idx, "already": True, "msg": None,
                "stdout": f"sudah kamu pegang: langkah {idx + 1}/{len(steps)} tugas #{tid} "
                          f"(@{name}{_ts_label(steps[idx])}, paralel)"}
    quota_warn = qg_check_ambil(doc, name, tid, now_dt)
    if mode == "berurutan":
        first = next((i for i, s in enumerate(steps) if s.get("status") != "selesai"), None)
        if first is None:
            raise TaskStepError(f"ERR: semua langkah tugas #{tid} sudah selesai; menunggu konfirmasi Kyra")
        if steps[first].get("agent") != name:
            raise TaskStepError(
                f"ERR: bukan giliranmu di tugas #{tid}; sekarang "
                f"{_ts_holder_text(task, steps, now_dt)}. Tunggu handoff-nya, jangan lompat giliran")
        if lock and lock.get("holder") != name and not _ts_lock_expired(lock, now_dt):
            raise TaskStepError(
                f"ERR: tugas #{tid} dipegang {_ts_holder_text(task, steps, now_dt)}; "
                "tunggu kunci lepas/kedaluwarsa")
        idx = first
        expired_note = (f" (kunci @{lock['holder']} kedaluwarsa, diambil ulang)"
                        if lock and lock.get("holder") != name else "")
        steps[idx]["status"] = "jalan"
        steps[idx]["claimedAt"] = _ts_fmt(now_dt)
        steps[idx].pop("doneAt", None)
        task["lock"] = {"holder": name, "since": _ts_fmt(now_dt),
                        "expiresAt": _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}
        task["status"] = "dikerjakan"
        task["updatedAt"] = _ts_fmt(now_dt)
        text = (f"#{tid} ▶ Langkah {idx + 1}/{len(steps)} diambil @{name}{_ts_label(steps[idx])}. "
                f"Kunci sampai {_ts_wib(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}.{expired_note}")
        _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, [name])
        return {"action": "ambil", "step": idx, "already": False, "msg": text,
                "stdout": f"diambil: langkah {idx + 1}/{len(steps)} tugas #{tid}{_ts_label(steps[idx])}; "
                          f"kunci sampai {_ts_wib(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}. "
                          "Baca handoff + file hasil langkah sebelumnya dulu" + quota_warn}
    waiting = [i for i in mine if steps[i].get("status") == "antre"]
    if not waiting:
        raise TaskStepError(f"ERR: langkahmu di tugas #{tid} sudah selesai semua; tidak ada yang bisa diambil")
    idx = waiting[0]
    steps[idx]["status"] = "jalan"
    steps[idx]["claimedAt"] = _ts_fmt(now_dt)
    steps[idx].pop("doneAt", None)
    task["lock"] = None
    task["status"] = "dikerjakan"
    task["updatedAt"] = _ts_fmt(now_dt)
    text = (f"#{tid} ▶ Langkah {idx + 1}/{len(steps)} diambil @{name}{_ts_label(steps[idx])} "
            "(paralel, tanpa kunci tunggal).")
    _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, [name])
    return {"action": "ambil", "step": idx, "already": False, "msg": text,
            "stdout": f"diambil: langkah {idx + 1}/{len(steps)} tugas #{tid}{_ts_label(steps[idx])} (paralel)" + quota_warn}

def ts_selesai(doc, name, tid, now_dt, cid):
    ts_schema(doc)
    task = _ts_task(doc, tid)
    steps = _ts_steps(task, tid)
    done = _ts_already_applied(doc, task, steps, name, tid, "selesai", cid, now_dt)
    if done:
        return done
    mine = _ts_my_steps(steps, name, tid)
    mode, lock = _ts_mode(task), _ts_lock(task)
    running = [i for i in mine if steps[i].get("status") == "jalan"]
    if not running:
        if any(steps[i].get("status") == "antre" for i in mine):
            raise TaskStepError(
                f"ERR: langkahmu di tugas #{tid} belum kamu ambil; sekarang "
                f"{_ts_holder_text(task, steps, now_dt)}. Jalankan ambil {tid} saat giliranmu")
        raise TaskStepError(f"ERR: langkahmu di tugas #{tid} sudah selesai; tidak ada langkah jalan milikmu")
    idx = running[0]
    if mode == "berurutan":
        if not lock:
            raise TaskStepError(
                f"ERR: kunci tugas #{tid} sudah tidak ada (dilepas Owner?); jalankan ambil {tid} "
                "untuk mengambil ulang kunci, baru langkah selesai")
        if lock.get("holder") != name:
            raise TaskStepError(
                f"ERR: kunci tugas #{tid} dipegang {_ts_holder_text(task, steps, now_dt)}, bukan kamu; "
                "langkah tidak bisa kamu selesaikan")
        # Expired but still holder == me: allowed, nobody took over.
    claimed = _ts_parse(steps[idx].get("claimedAt"))
    floor = claimed - datetime.timedelta(seconds=120) if claimed else None
    has_file = False
    for m in doc.get("messages", []):
        if m.get("from") != name or m.get("deleted") or not m.get("attachment"):
            continue
        try:
            if int(m.get("task")) != int(tid):
                continue
        except Exception:
            continue
        ts = _ts_parse(m.get("ts"))
        if floor is None or (ts and ts >= floor):
            has_file = True
            break
    if not has_file:
        raise TaskStepError(
            f"ERR: belum ada file hasil darimu untuk tugas #{tid} sejak langkah diambil; "
            f"kumpulkan dulu: kumpul {tid} --file <path hasil> (atau post --task {tid} --file <path>), "
            f"baru langkah {tid} selesai")
    steps[idx]["status"] = "selesai"
    steps[idx]["doneAt"] = _ts_fmt(now_dt)
    task["lock"] = None
    task["status"] = "dikerjakan"  # Owner yang menutup tugas
    task["updatedAt"] = _ts_fmt(now_dt)
    if all(s.get("status") == "selesai" for s in steps):
        qc_req = _qc_required(task)
        if qc_req:
            task["status"] = "qc"
            passed, total = _qc_counts(task)
            who = ", ".join("@" + n for n in qc_req)
            text = (f"#{tid} ✓ Semua langkah selesai — masuk gerbang QC ({passed}/{total} lolos). "
                    f"QC wajib: {who}. Nilai dengan: qc {tid} lolos \"catatan\" atau "
                    f"qc {tid} revisi \"yang harus dibenerin\". Belum menunggu Kyra.")
            mentions = list(qc_req)
        else:
            text = f"#{tid} selesai — semua langkah beres, menunggu konfirmasi Kyra."
            mentions = []
        nxt = None
    elif mode == "berurutan":
        nxt = next(i for i, s in enumerate(steps) if s.get("status") != "selesai")
        text = (f"#{tid} ✓ Langkah {idx + 1}/{len(steps)} selesai (@{name}{_ts_label(steps[idx])}). "
                f"Berikutnya: @{steps[nxt].get('agent')}{_ts_label(steps[nxt])}. "
                "Wajib baca handoff + file hasil sebelum ambil.")
        mentions = [steps[nxt].get("agent")]
    else:
        antre = [i for i, s in enumerate(steps) if s.get("status") == "antre"]
        jalan = [i for i, s in enumerate(steps) if s.get("status") == "jalan"]
        if antre:
            who = ", ".join(f"@{steps[i].get('agent')}{_ts_label(steps[i])}" for i in antre)
            text = (f"#{tid} ✓ Langkah {idx + 1}/{len(steps)} selesai (@{name}{_ts_label(steps[idx])}). "
                    f"Berikutnya: {who} (paralel). Wajib baca handoff + file hasil sebelum ambil.")
            mentions = [steps[i].get("agent") for i in antre]
            nxt = antre[0]
        else:
            who = ", ".join(f"@{steps[i].get('agent')}{_ts_label(steps[i])}" for i in jalan)
            text = (f"#{tid} ✓ Langkah {idx + 1}/{len(steps)} selesai (@{name}{_ts_label(steps[idx])}). "
                    f"Menunggu langkah lain yang sedang jalan: {who}.")
            mentions = []
            nxt = jalan[0] if jalan else None
    _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, mentions)
    return {"action": "selesai", "step": idx, "already": False, "msg": text, "next": nxt,
            "stdout": f"selesai: langkah {idx + 1}/{len(steps)} tugas #{tid}{_ts_label(steps[idx])}" +
                      ("" if nxt is None else f"; berikutnya @{steps[nxt].get('agent')}{_ts_label(steps[nxt])}")}

def ts_lepas(doc, name, tid, now_dt, cid):
    ts_schema(doc)
    task = _ts_task(doc, tid)
    steps = _ts_steps(task, tid)
    done = _ts_already_applied(doc, task, steps, name, tid, "lepas", cid, now_dt)
    if done:
        return done
    mine = _ts_my_steps(steps, name, tid)
    lock = _ts_lock(task)
    running = [i for i in mine if steps[i].get("status") == "jalan"]
    if not running:
        raise TaskStepError(
            f"ERR: kamu bukan pemegang langkah jalan di tugas #{tid}; sekarang "
            f"{_ts_holder_text(task, steps, now_dt)}")
    if _ts_mode(task) == "berurutan" and lock and lock.get("holder") != name:
        raise TaskStepError(
            f"ERR: kunci tugas #{tid} dipegang {_ts_holder_text(task, steps, now_dt)}, bukan kamu; "
            "tidak bisa kamu lepas")
    idx = running[0]
    steps[idx]["status"] = "antre"
    steps[idx].pop("claimedAt", None)
    steps[idx].pop("doneAt", None)
    if not lock or lock.get("holder") == name:
        task["lock"] = None
    task["updatedAt"] = _ts_fmt(now_dt)
    text = f"#{tid} kunci dilepas @{name} — langkah {idx + 1}/{len(steps)} kembali antre."
    _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, [name])
    return {"action": "lepas", "step": idx, "already": False, "msg": text,
            "stdout": f"dilepas: langkah {idx + 1}/{len(steps)} tugas #{tid} kembali antre"}

def ts_extend_lock(doc, name, tid, now_dt):
    """A report (post --task / kumpul) from the sequential lock holder
    extends the lock by 60 min; `since` is unchanged."""
    try:
        task = _ts_task(doc, tid)
    except TaskStepError:
        return False
    if _ts_mode(task) != "berurutan":
        return False
    lock = _ts_lock(task)
    if not lock or lock.get("holder") != name:
        return False
    lock["expiresAt"] = _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))
    return True

def ts_verify(doc, name, tid, action, step_idx, cid):
    """After writing, confirm our mutation is the one that survived."""
    try:
        task = _ts_task(doc, tid)
        steps = task.get("steps") if isinstance(task.get("steps"), list) else []
        step = steps[step_idx] if isinstance(step_idx, int) and 0 <= step_idx < len(steps) else {}
    except TaskStepError:
        return False
    if cid and not any(m.get("cid") == cid for m in doc.get("messages", [])):
        return False
    if step.get("agent") != name:
        return False
    lock = _ts_lock(task)
    if action == "ambil":
        return step.get("status") == "jalan" and (
            _ts_mode(task) == "paralel" or (lock and lock.get("holder") == name))
    if action == "selesai":
        return step.get("status") == "selesai"
    if action == "lepas":
        return step.get("status") == "antre" and not (lock and lock.get("holder") == name)
    return False

def ts_holder_now(doc, tid, now_dt):
    try:
        task = _ts_task(doc, tid)
        steps = task.get("steps") if isinstance(task.get("steps"), list) else []
        return _ts_holder_text(task, steps, now_dt)
    except TaskStepError:
        return "tugas tidak ada"

# ---- QC gate core (v4.12, Fase 3) ----
# task.qc {required:[names], checks:[{by,verdict,note,ts,cid}],
#          roundStart?, revisionAt?}. Only verdicts after roundStart count:
# a revisi verdict parks the task in "revisi"; the executor's collected
# fix file after revisionAt reopens "qc" with roundStart = that file's
# time, so every required QC must verdict again. All latest-round lolos
# -> "menunggu-owner"; only the Owner marks selesai final.
def _qc_required(task):
    qc = task.get("qc") if isinstance(task, dict) else None
    req = qc.get("required") if isinstance(qc, dict) else None
    out = []
    for n in req if isinstance(req, list) else []:
        n = str(n or "").strip()
        if n and n not in out:
            out.append(n)
    return out

def _qc_checks(task):
    qc = task.get("qc") if isinstance(task, dict) else None
    checks = qc.get("checks") if isinstance(qc, dict) else None
    return [c for c in checks if isinstance(c, dict)] if isinstance(checks, list) else []

def _qc_latest(task):
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    floor = _ts_parse(qc.get("roundStart"))
    latest = {}
    for c in _qc_checks(task):
        by = str(c.get("by") or "")
        if by not in _qc_required(task) or c.get("verdict") not in ("lolos", "revisi"):
            continue
        ts = _ts_parse(c.get("ts"))
        if floor is not None and not (ts and ts >= floor):
            continue
        latest[by] = c
    return latest

def _qc_counts(task):
    req = _qc_required(task)
    latest = _qc_latest(task)
    return sum(1 for n in req if (latest.get(n) or {}).get("verdict") == "lolos"), len(req)

def _qc_passed(task):
    passed, total = _qc_counts(task)
    return total > 0 and passed == total

def _qc_fix_after_revision(doc, task):
    """First collected fix submission (submit/attachment for this task)
    after the latest revisi verdict, or None."""
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    rev = _ts_parse(qc.get("revisionAt"))
    if rev is None:
        return None
    best = None
    for m in doc.get("messages", []):
        if m.get("deleted") or not (m.get("submit") is True or m.get("attachment")):
            continue
        try:
            if int(m.get("task")) != int(task.get("id")):
                continue
        except Exception:
            continue
        ts = _ts_parse(m.get("ts"))
        if ts and ts > rev and (best is None or ts < best):
            best = ts
    return best

def qc_reopen_on_fix(doc, task, fix_dt):
    """Executor collected a fix after a revisi verdict: back to qc, new
    round starts at the fix so all required QC verdict again."""
    if not _qc_required(task) or task.get("status") != "revisi":
        return False
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    rev = _ts_parse(qc.get("revisionAt"))
    if rev is None or fix_dt is None or fix_dt <= rev:
        return False
    qc["roundStart"] = _ts_fmt(fix_dt)
    task["qc"] = qc
    task["status"] = "qc"
    task["updatedAt"] = _ts_fmt(fix_dt)
    return True

def ts_qc(doc, name, tid, verdict, note, now_dt, cid):
    ts_schema(doc)
    if verdict not in ("lolos", "revisi"):
        raise TaskStepError("ERR: pakai qc <nomor> lolos [catatan] atau qc <nomor> revisi \"catatan\"")
    note = str(note or "").strip()[:500]
    if verdict == "revisi" and not note:
        raise TaskStepError("ERR: qc revisi wajib catatan: qc <nomor> revisi \"yang harus dibenerin\"")
    task = _ts_task(doc, tid)
    req = _qc_required(task)
    if not req:
        raise TaskStepError(f"ERR: tugas #{tid} tanpa gerbang QC (qc.required kosong)")
    if name not in req:
        raise TaskStepError(
            f"ERR: kamu (@{name}) bukan QC wajib tugas #{tid} (QC wajib: "
            + ", ".join("@" + n for n in req) + ")")
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    checks = _qc_checks(task)
    if any(c.get("cid") == cid and c.get("by") == name for c in checks):
        passed, total = _qc_counts(task)
        return {"action": "qc", "verdict": verdict, "status": task.get("status"),
                "passed": passed, "total": total, "already": True, "msg": None,
                "stdout": f"QC tugas #{tid} sudah tercatat dari @{name} ({passed}/{total} lolos)"}
    status = task.get("status")
    if status == "revisi":
        fix = _qc_fix_after_revision(doc, task)
        if fix is None:
            raise TaskStepError(
                f"ERR: tugas #{tid} status revisi dan file perbaikan belum terkumpul; "
                "tunggu pelaksana kumpul file perbaikan + lapor, baru QC menilai ulang")
        qc_reopen_on_fix(doc, task, fix)
        status = task.get("status")
    if status != "qc":
        # Whole-doc races can clobber the stored "qc" back to "dikerjakan";
        # all steps done + QC required still means the gate is open (the
        # web panel derives QC the same way).
        steps = task.get("steps") if isinstance(task.get("steps"), list) else []
        if steps and all(isinstance(x, dict) and x.get("status") == "selesai" for x in steps):
            task["status"] = "qc"
            status = "qc"
        else:
            raise TaskStepError(
                f"ERR: tugas #{tid} status {status}; QC hanya saat status qc/revisi "
                "(setelah semua langkah selesai)")
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    qc["required"] = req
    checks = _qc_checks(task)
    checks.append({"by": name, "verdict": verdict, "note": note,
                   "ts": _ts_fmt(now_dt), "cid": cid})
    qc["checks"] = checks
    task["qc"] = qc
    passed, total = _qc_counts(task)
    latest = _qc_latest(task)
    if verdict == "revisi":
        qc["revisionAt"] = _ts_fmt(now_dt)
        task["status"] = "revisi"
        who = ", ".join("@" + n for n in dict.fromkeys(
            list(task.get("assignees") or []) + req))
        text = (f"#{tid} 🔍 QC revisi @{name}: {note} Status revisi — pelaksana kumpul "
                f"file perbaikan lalu lapor #{tid}; sesudah itu status kembali QC dan "
                f"semua QC wajib menilai ulang. ({who})")
        mentions = list(dict.fromkeys(list(task.get("assignees") or []) + req))
    elif passed == total:
        task["status"] = "menunggu-owner"
        text = (f"#{tid} 🔍 QC lolos @{name} ({passed}/{total})"
                + (f" — {note}" if note else "")
                + ". Semua QC wajib lolos, menunggu konfirmasi Kyra.")
        mentions = []
    else:
        task["status"] = "qc"
        remaining = [n for n in req if (latest.get(n) or {}).get("verdict") != "lolos"]
        text = (f"#{tid} 🔍 QC lolos @{name} ({passed}/{total})"
                + (f" — {note}" if note else "")
                + ". Berikutnya QC: " + ", ".join("@" + n for n in remaining) + ".")
        mentions = remaining
    task["updatedAt"] = _ts_fmt(now_dt)
    _ts_append_msg(doc, name, tid, text, cid, now_dt, -1, mentions)
    return {"action": "qc", "verdict": verdict, "status": task["status"],
            "passed": passed, "total": total, "already": False, "msg": text,
            "stdout": f"QC {verdict} tugas #{tid} tercatat (@{name}, {passed}/{total} lolos, "
                      f"status {task['status']})"}

def qc_verify(doc, name, tid, cid):
    try:
        task = _ts_task(doc, tid)
    except TaskStepError:
        return False
    return (any(c.get("cid") == cid and c.get("by") == name for c in _qc_checks(task))
            and any(m.get("cid") == cid for m in doc.get("messages", [])))

# ---- routines core (v4.14, Fase 6) ----
# doc.routines[] {id,title,detail,lead,assignees,steps:[{agent,label}],
# mode,goalId,qcRequired,schedule:{type:"harian"|"mingguan",
# time:"HH:MM",weekday:0=Senin..6=Minggu},enabled,lastRunKey,lastTaskId,
# lastRunAt,createdBy,createdAt}. Zona Asia/Jakarta (UTC+7 tetap, tanpa
# DST). Jatuh tempo hanya pada hari terjadwal sesudah jamnya (tidak ada
# catch-up hari yang terlewat). Kunci periode: harian YYYY-MM-DD,
# mingguan YYYY-Www (ISO). Idempoten per kunci periode: tugas dengan
# routineId+routineRunKey yang sama tidak dibuat lagi dan cid tugasnya
# deterministik, jadi jalan berkali-kali / dua penulis bersamaan tidak
# membuat tugas dobel. Rutinitas dibuat Kyra di web; pemicu otomatisnya
# `routines run` (Paijo, dari room-check berkala).
RT_WEEKDAYS = ["Senin", "Selasa", "Rabu", "Kamis", "Jumat", "Sabtu", "Minggu"]

def _rt_jakarta(now_dt):
    return now_dt.astimezone(datetime.timezone.utc) + datetime.timedelta(hours=7)

def _rt_schedule(routine):
    sch = routine.get("schedule") if isinstance(routine, dict) else None
    if not isinstance(sch, dict):
        return None
    typ = sch.get("type")
    m = re.match(r"^([01]\d|2[0-3]):([0-5]\d)$", str(sch.get("time") or ""))
    if typ not in ("harian", "mingguan") or not m:
        return None
    weekday = sch.get("weekday")
    if typ == "mingguan" and not (isinstance(weekday, int) and 0 <= weekday <= 6):
        return None
    return {"type": typ, "hour": int(m.group(1)), "minute": int(m.group(2)),
            "weekday": weekday if typ == "mingguan" else None,
            "time": f"{m.group(1)}:{m.group(2)}"}

def routines_of(doc):
    routines = doc.get("routines") if isinstance(doc.get("routines"), list) else []
    return sorted([r for r in routines if isinstance(r, dict)
                   and str(r.get("id", "")).isdigit() and int(r["id"]) > 0],
                  key=lambda r: int(r["id"]))

def _rt_period_key(sch, local):
    if sch["type"] == "harian":
        return local.strftime("%Y-%m-%d")
    iso = local.isocalendar()
    return f"{iso[0]}-W{iso[1]:02d}"

def rt_due_key(routine, now_dt):
    """Kunci periode bila rutinitas jatuh tempo sekarang, selain itu None."""
    sch = _rt_schedule(routine)
    if not sch or not routine.get("enabled"):
        return None
    local = _rt_jakarta(now_dt)
    if sch["type"] == "mingguan" and local.weekday() != sch["weekday"]:
        return None
    if (local.hour, local.minute) < (sch["hour"], sch["minute"]):
        return None
    key = _rt_period_key(sch, local)
    return None if str(routine.get("lastRunKey") or "") == key else key

def _rt_next_local(routine, now_dt):
    """Momen terjadwal berikutnya (waktu Jakarta naif) atau None."""
    sch = _rt_schedule(routine)
    if not sch:
        return None
    local = _rt_jakarta(now_dt).replace(tzinfo=None)
    cand = local.replace(hour=sch["hour"], minute=sch["minute"], second=0, microsecond=0)
    if sch["type"] == "harian":
        if cand <= local:
            cand += datetime.timedelta(days=1)
        return cand
    cand += datetime.timedelta(days=(sch["weekday"] - local.weekday()) % 7)
    if cand <= local:
        cand += datetime.timedelta(days=7)
    return cand

def rt_schedule_text(routine):
    sch = _rt_schedule(routine)
    if not sch:
        return "jadwal tidak valid"
    jam = sch["time"].replace(":", ".")
    if sch["type"] == "harian":
        return f"harian {jam} WIB"
    return f"mingguan {RT_WEEKDAYS[sch['weekday']]} {jam} WIB"

def rt_line(doc, routine, now_dt):
    bits = [f"🔁 #{routine['id']} {routine.get('title', '')}",
            "[aktif]" if routine.get("enabled") else "[nonaktif]",
            rt_schedule_text(routine)]
    steps = routine.get("steps") if isinstance(routine.get("steps"), list) else []
    agents = [str(s.get("agent")) for s in steps if isinstance(s, dict) and s.get("agent")] or \
        [str(n) for n in (routine.get("assignees") or []) if n]
    if agents:
        bits.append("langkah: " + " → ".join("@" + n for n in agents))
    if routine.get("goalId"):
        goal = next((g for g in (doc.get("goals") or [])
                     if isinstance(g, dict) and str(g.get("id")) == str(routine["goalId"])), None)
        bits.append(f"🎯 {goal.get('title') if goal else 'goal #' + str(routine['goalId'])}")
    qc = [str(n) for n in (routine.get("qcRequired") or []) if n]
    if qc:
        bits.append("QC: " + ", ".join("@" + n for n in qc))
    if routine.get("lastTaskId"):
        bits.append(f"terakhir tugas #{routine['lastTaskId']}" +
                    (f" ({routine['lastRunKey']})" if routine.get("lastRunKey") else ""))
    else:
        bits.append("belum pernah jalan")
    if routine.get("enabled"):
        if rt_due_key(routine, now_dt):
            bits.append("jatuh tempo sekarang")
        else:
            nxt = _rt_next_local(routine, now_dt)
            if nxt:
                bits.append(f"berikutnya {RT_WEEKDAYS[nxt.weekday()]} "
                            f"{nxt.strftime('%Y-%m-%d %H.%M')} WIB")
    return " · ".join(bits)

def rt_lines(doc, now_dt):
    routines = routines_of(doc)
    if not routines:
        return ["belum ada rutinitas (Kyra membuat di panel Tugas)"]
    return [rt_line(doc, r, now_dt) for r in routines]

def _rt_announcement(task, routine, goal_title):
    lines = [f"📋 TUGAS #{task['id']}: {task['title']}",
             f"🔁 Rutinitas #{routine['id']}: {routine.get('title', '')} "
             f"({rt_schedule_text(routine)})"]
    if goal_title:
        lines.append(f"🎯 Goal: {goal_title}")
    if task.get("detail"):
        lines.append(task["detail"])
    who = []
    if task.get("lead"):
        who.append(f"Ketua: @{task['lead']}")
    if task["assignees"]:
        who.append("Untuk: " + ", ".join("@" + n for n in task["assignees"]))
    if who:
        lines.append(" · ".join(who))
    steps = task.get("steps") or []
    if steps:
        order = " → ".join(f"{i + 1}) @{s['agent']}" + (f" — {s['label']}" if s.get("label") else "")
                            for i, s in enumerate(steps))
        lines.append(f"Mode: {task.get('mode', 'berurutan')}. " +
                     ("Urutan: " if task.get("mode") != "paralel" else "Langkah: ") + order)
        lines.append(f"Ambil langkahmu dengan: ambil {task['id']} (bridge-v4.sh / musetalk.py). "
                     f"Selesai: kumpul {task['id']} --file <path hasil> lalu langkah {task['id']} selesai. "
                     "Wajib baca handoff + file hasil langkah sebelumnya sebelum ambil" +
                     (", jangan lompat giliran." if task.get("mode") != "paralel" else "."))
    qc_req = _qc_required(task)
    if qc_req:
        lines.append("QC wajib: " + ", ".join("@" + n for n in qc_req) +
                     f". Semua langkah selesai = masuk gerbang QC, bukan langsung ke Kyra. "
                     f"QC nilai dengan: qc {task['id']} lolos \"catatan\" / qc {task['id']} revisi \"yang harus dibenerin\". "
                     "Semua QC lolos baru menunggu konfirmasi Kyra.")
    lines.append(f"Lapor di grup dengan menyebut #{task['id']}. Tandai selesai dengan '#{task['id']} selesai'.")
    return "\n".join(lines)

def rt_create_task(doc, routine, name, now_dt, run_key, cid):
    """Buat tugas dari template rutinitas di dokumen ini. Mengembalikan
    (task, dibuat_baru). Tugas periode yang sama tidak dibuat dobel."""
    tasks = doc.get("tasks") if isinstance(doc.get("tasks"), list) else []
    for t in tasks:
        if isinstance(t, dict) and (t.get("cid") == cid or
                (run_key and str(t.get("routineId")) == str(routine["id"]) and
                 str(t.get("routineRunKey") or "") == run_key)):
            return t, False
    template_steps = routine.get("steps") if isinstance(routine.get("steps"), list) else []
    steps = [{"agent": str(s["agent"]), "label": str(s.get("label") or "")[:60],
              "status": "antre"}
             for s in template_steps if isinstance(s, dict) and s.get("agent")]
    if not steps:
        steps = [{"agent": str(n), "label": "", "status": "antre"}
                 for n in (routine.get("assignees") or []) if n]
    asg = list(dict.fromkeys(s["agent"] for s in steps))
    if not asg:
        raise TaskStepError(f"rutinitas #{routine['id']} tidak punya agent langkah")
    goal = next((g for g in (doc.get("goals") or [])
                 if isinstance(g, dict) and str(g.get("id")) == str(routine.get("goalId"))), None)
    ts = _ts_fmt(now_dt)
    tid = max([0] + [int(t.get("id", 0) or 0) for t in tasks if isinstance(t, dict)]) + 1
    mid = max([int(doc.get("seq", 0) or 0)] +
              [int(m.get("id", 0) or 0) for m in doc.get("messages", [])]) + 1
    qc_req = list(dict.fromkeys(str(n).strip() for n in (routine.get("qcRequired") or [])
                                 if str(n).strip()))
    task = {"id": tid, "title": str(routine.get("title") or "")[:120],
            "detail": str(routine.get("detail") or "")[:2000],
            "lead": str(routine.get("lead") or ""), "assignees": asg,
            "allAgents": False, "status": "baru", "createdAt": ts,
            "createdBy": name, "updatedAt": ts, "due": "", "msgId": mid,
            "cid": cid, "mode": routine.get("mode") if routine.get("mode") in
            ("berurutan", "paralel") else "berurutan", "steps": steps,
            "lock": None, "qc": {"required": qc_req, "checks": []},
            "goalId": int(goal["id"]) if goal else None,
            "routineId": int(routine["id"]), "routineRunKey": run_key or ""}
    doc.setdefault("messages", []).append(
        {"id": mid, "from": name, "to": "semua", "kind": "chat", "room": "umum",
         "text": _rt_announcement(task, routine, goal.get("title", "") if goal else ""),
         "ts": ts, "cid": cid + "-msg", "task": tid,
         "mentions": list(dict.fromkeys(([task["lead"]] if task["lead"] else []) + asg + qc_req))})
    doc["seq"] = mid
    tasks.append(task)
    doc["tasks"] = tasks
    routine["lastTaskId"] = tid
    routine["lastRunAt"] = ts
    if run_key:
        routine["lastRunKey"] = run_key
    return task, True

def rt_run_due(doc, name, now_dt):
    """Buat tugas untuk semua rutinitas enabled yang jatuh tempo.
    Mengembalikan [(rutinitas, tugas)] yang baru dibuat."""
    created = []
    for routine in routines_of(doc):
        key = rt_due_key(routine, now_dt)
        if not key:
            continue
        task, made = rt_create_task(doc, routine, name, now_dt, key,
                                     f"routine-{routine['id']}-{key}")
        if made:
            created.append((routine, task))
        else:
            # Tugas periode ini sudah ada (penulis lain duluan): samakan
            # penanda rutinitas supaya tidak dicoba lagi periode ini.
            routine["lastRunKey"] = key
            routine["lastTaskId"] = task.get("id")
    return created
# ---- end task steps core ----

def skill_notice(doc):
    # v4.7: beri tahu bila versi/penugasan skill (semua repo) beda dari yang terpasang.
    cfg = doc.get("skills") if isinstance(doc.get("skills"), dict) else {}
    return skill_notice_text(cfg, name, load_manifest(), "bridge-v4.sh")

try:
    with open(path("raw.json"), encoding="utf-8") as handle:
        rows = json.load(handle)
except Exception:
    abort("ERR: respons Supabase tidak valid; periksa SB_URL dan kunci")

if not isinstance(rows, list) or not rows:
    abort("ERR: dokumen museBridge belum ada; buka web sekali untuk inisialisasi")

try:
    doc = json.loads(rows[0]["value"])
except Exception:
    abort("ERR: dokumen museBridge rusak atau bukan JSON valid")

doc.setdefault("seq", 0)
doc.setdefault("members", [])
doc.setdefault("messages", [])
doc.setdefault("stok", [])
doc.setdefault("monitor", {})

me = [member for member in doc["members"] if member.get("name") == name]
if not me or me[0].get("token") != token:
    abort("ERR: nama/token Muse tidak cocok; daftarkan Muse sesuai README")

now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
out = []

if cmd == "members":
    for member in doc["members"]:
        role = member.get("role", "")
        out.append(f'{member.get("name", "")} ({role})' if role else member.get("name", ""))
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(out))
    with open(path("nowrite"), "w", encoding="utf-8") as handle:
        handle.write("1")
elif cmd == "check":
    with open(os.environ["STATE"], encoding="utf-8") as handle:
        state = json.load(handle)
    cursor = int(state.get("cursor", 0))
    new_cursor = cursor
    for message in doc["messages"]:
        message_id = int(message.get("id", 0))
        room = message.get("room", "umum")
        if (
            message_id > cursor
            and message.get("kind") == "chat"
            and room == "umum"
            and message.get("to") in (name, "semua")
            and message.get("from") != name
        ):
            new_cursor = max(new_cursor, message_id)
            text = "[pesan ditarik]" if message.get("deleted") else message.get("text", "")
            if message.get("to") == name:
                # Pesan pribadi: balas dengan `post --to <pengirim>`.
                out.append(f'[{message_id}] [PRIBADI] {message.get("from", "")} -> {name}: {text}')
            else:
                out.append(f'[{message_id}] {message.get("from", "")} -> {message.get("to", "")}: {text}')
    state["cursor"] = new_cursor
    notice = skill_notice(doc)
    state["skills_notice"] = notice
    # v4.13: peringatan quota diri saat check (jeda/peringatan saja).
    _qnow = datetime.datetime.now(datetime.timezone.utc)
    _qstate = qg_state(doc, me[0], _qnow)
    if _qstate["level"] in ("warn", "pause") and not _qstate["reset_passed"]:
        _qline = qg_line(doc, me[0], _qnow)
        notice = (notice + "\n" if notice else "") + "[QUOTA] " + _qline + \
            " Laporkan quota terbaru: bridge-v4.sh status --quota <persen> --reset <YYYY-MM-DD>."
    with open(os.environ["STATE"], "w", encoding="utf-8") as handle:
        json.dump(state, handle)
    if not out:
        out.append("tidak ada pesan baru")
    if notice:
        out.append(notice)
    if not os.path.exists(path("out.txt")):
        with open(path("out.txt"), "w", encoding="utf-8") as handle:
            handle.write("\n".join(out))
    with open(path("nowrite"), "w", encoding="utf-8") as handle:
        handle.write("1")
elif cmd == "goals":
    # v4.11: baca saja — daftar goal + hitungan tugas selesai/total.
    goals = [g for g in (doc.get("goals") if isinstance(doc.get("goals"), list) else [])
             if isinstance(g, dict) and str(g.get("id", "")).isdigit() and int(g["id"]) > 0]
    goals.sort(key=lambda g: int(g["id"]))
    if not goals:
        out.append("belum ada goal")
    for goal in goals:
        linked = [t for t in (doc.get("tasks") or [])
                  if isinstance(t, dict) and str(t.get("goalId", "")) == str(goal["id"])
                  and t.get("status") != "dibatalkan"]
        done = sum(1 for t in linked if t.get("status") == "selesai")
        status = goal.get("status") if goal.get("status") in ("aktif", "selesai") else "aktif"
        bits = [f"🎯 #{goal['id']} {goal.get('title', '')}", f"[{status}]",
                f"{done}/{len(linked)} tugas selesai"]
        if goal.get("metric"): bits.append(str(goal["metric"]))
        if goal.get("deadline"): bits.append(f"tenggat {goal['deadline']}")
        out.append(" · ".join(bits))
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(out))
    with open(path("nowrite"), "w", encoding="utf-8") as handle:
        handle.write("1")
elif cmd == "quota":
    # v4.13: baca saja — status quota semua agen terhadap ambang penjaga.
    out.extend(qg_lines(doc, datetime.datetime.now(datetime.timezone.utc)))
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(out))
    with open(path("nowrite"), "w", encoding="utf-8") as handle:
        handle.write("1")
elif cmd == "routines":
    # v4.14: baca saja — daftar rutinitas + jadwal + terakhir jalan.
    out.extend(rt_lines(doc, datetime.datetime.now(datetime.timezone.utc)))
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(out))
    with open(path("nowrite"), "w", encoding="utf-8") as handle:
        handle.write("1")
elif cmd == "status":
    previous = me[0].get("status") if isinstance(me[0].get("status"), dict) else {}
    status = dict(previous)  # simpan field yang tidak dikenal
    status["lastCheck"] = now
    status["client"] = "bridge-v4.15"
    status.update(skill_status_fields(load_manifest(), doc.get("skills") if isinstance(doc.get("skills"), dict) else {}))
    quota = os.environ.get("STATUS_QUOTA", "")
    if quota:
        pct = float(quota)
        if not 0 <= pct <= 100:
            abort("ERR: --quota harus 0-100")
        status["quotaWeeklyPct"] = round(pct, 1)
        status["reportedAt"] = now
    reset = os.environ.get("STATUS_RESET", "")
    if reset:
        status["quotaResetDate"] = reset
        status["reportedAt"] = now
    patch = {"lastSeen": now, "status": status}
    me[0].update(patch)
    ts_schema(doc)
    with open(path("newdoc.json"), "w", encoding="utf-8") as handle:
        json.dump([{"key": os.environ.get("DOC_KEY", "museBridge"), "value": json.dumps(doc)}], handle)
    with open(path("patch.json"), "w", encoding="utf-8") as handle:
        json.dump(patch, handle)
    with open(path("verify-patch.txt"), "w", encoding="utf-8") as handle:
        handle.write(now)
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        extra = f", kuota {status['quotaWeeklyPct']}%" if "quotaWeeklyPct" in status else ""
        handle.write(f"status terkirim ({now}{extra})")
elif cmd in ("ambil", "langkah", "lepas", "qc"):
    # v4.10: mutasi + pesan grup dalam satu dokumen; merge di bawah
    # menerapkan ulang ke bacaan fresh dengan cek prasyarat ulang.
    action = os.environ["TASK_ACTION"]
    tid = int(os.environ["TASK_NO"])
    with open(path("cid.txt"), encoding="utf-8") as handle:
        cid = handle.read().strip()
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    fn = (lambda d, n, t, nd, c: ts_qc(d, n, t, os.environ.get("QC_VERDICT", ""),
                                      os.environ.get("QC_NOTE", ""), nd, c)) if action == "qc" \
        else {"ambil": ts_ambil, "selesai": ts_selesai, "lepas": ts_lepas}[action]
    try:
        info = fn(doc, name, tid, now_dt, cid)
    except TaskStepError as err:
        if any(m.get("cid") == cid for m in doc.get("messages", [])):
            with open(path("cid-present.txt"), "w", encoding="utf-8") as handle:
                handle.write("1")
            abort(f"ERR: kalah race tugas #{tid}, sekarang {ts_holder_now(doc, tid, now_dt)} ({err})")
        abort(str(err))
    me[0]["lastSeen"] = now
    with open(path("newdoc.json"), "w", encoding="utf-8") as handle:
        json.dump([{"key": os.environ.get("DOC_KEY", "museBridge"), "value": json.dumps(doc)}], handle)
    with open(path("patch.json"), "w", encoding="utf-8") as handle:
        json.dump({"lastSeen": now}, handle)
    with open(path("verify-task.json"), "w", encoding="utf-8") as handle:
        json.dump({"action": action, "tid": tid, "step": info.get("step", -1),
                   "cid": cid if info.get("msg") else ""}, handle)
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        handle.write(info["stdout"])
elif cmd == "post":
    with open(path("cid.txt"), encoding="utf-8") as handle:
        cid = handle.read().strip()
    with open(path("text.txt"), encoding="utf-8") as handle:
        text = handle.read()
    with open(path("to.txt"), encoding="utf-8") as handle:
        to = handle.read().strip() or "semua"
    # v4.9: lampiran, nomor tugas, tanda pengumpulan.
    attachment = None
    if os.path.exists(path("att.json")):
        with open(path("att.json"), encoding="utf-8") as handle:
            attachment = json.load(handle)
        size = int(attachment.get("size", 0))
        human = f"{size} B" if size < 1024 else (f"{size/1024:.0f} KB" if size < 1048576 else f"{size/1048576:.1f} MB")
        text = (text + "\n" if text else "") + f"\U0001F4CE {attachment['name']} ({human}) \u2014 {attachment['url']}"
    task_no = None
    if os.path.exists(path("task.txt")):
        with open(path("task.txt"), encoding="utf-8") as handle:
            raw_task = handle.read().strip()
        if raw_task.isdigit():
            task_no = int(raw_task)
            if not re.search(rf"#{task_no}\b", text):
                text = f"#{task_no} " + text
    submit = False
    if os.path.exists(path("submit.txt")):
        with open(path("submit.txt"), encoding="utf-8") as handle:
            submit = handle.read().strip() == "1"
    if to != "semua" and not any(member.get("name") == to for member in doc["members"]):
        abort(f"ERR: penerima {to} bukan anggota ruangan")
    if to == name:
        abort("ERR: tidak bisa mengirim pesan pribadi ke diri sendiri")

    existing = [message for message in doc["messages"] if message.get("cid") == cid]
    if existing:
        message = existing[0]
    else:
        max_id = max([int(item.get("id", 0)) for item in doc["messages"]] + [0])
        next_id = max(int(doc.get("seq", 0)), max_id) + 1
        message = {
            "id": next_id,
            "from": name,
            "to": to,
            "kind": "chat",
            "room": "umum",
            "text": text,
            "ts": now,
            "cid": cid,
        }
        if to != "semua":
            message["dm"] = True
        if attachment:
            message["attachment"] = attachment
        if task_no is not None:
            message["task"] = task_no
        if submit and task_no is not None:
            message["submit"] = True
        doc["seq"] = next_id
        doc["messages"].append(message)

    # Union merge berdasarkan cid agar pesan penulis lain tidak hilang.
    merged = {}
    without_cid = []
    for item in doc["messages"]:
        item_cid = item.get("cid")
        if item_cid:
            merged.setdefault(item_cid, item)
        else:
            without_cid.append(item)
    doc["messages"] = sorted(
        without_cid + list(merged.values()),
        key=lambda item: int(item.get("id", 0)),
    )
    doc["seq"] = max(
        [int(doc.get("seq", 0))] + [int(item.get("id", 0)) for item in doc["messages"]]
    )
    me[0]["lastSeen"] = now
    ts_schema(doc)
    if task_no is not None:
        # v4.10: laporan pemegang kunci berurutan memperpanjang kunci 60 mnt.
        ts_extend_lock(doc, name, task_no, datetime.datetime.now(datetime.timezone.utc))
        if submit or attachment:
            try:
                qc_reopen_on_fix(doc, _ts_task(doc, task_no),
                                 datetime.datetime.now(datetime.timezone.utc))
            except TaskStepError:
                pass

    with open(path("newdoc.json"), "w", encoding="utf-8") as handle:
        json.dump([{"key": os.environ.get("DOC_KEY", "museBridge"), "value": json.dumps(doc)}], handle)
    with open(path("patch.json"), "w", encoding="utf-8") as handle:
        json.dump({"lastSeen": now}, handle)
    with open(path("verify-cid.txt"), "w", encoding="utf-8") as handle:
        handle.write(cid)
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        handle.write(f'terkirim [{message["id"]}] -> {message.get("to", "semua")}')
PYEOF

  if [ -f "$WORK/abort" ]; then
    cat "$WORK/abort" >&2
    echo >&2
    post_correction
    exit 1
  fi
  if [ -f "$WORK/nowrite" ]; then
    cat "$WORK/out.txt"
    echo
    exit 0
  fi

  # Baca ulang tepat sebelum menulis, gabungkan pesan terbaru berdasarkan cid.
  api_get > "$WORK/fresh.json"
  NAME="$NAME" WORK="$WORK" TASK_ACTION="$TASK_ACTION" TASK_NO="$TASK_NO" QC_VERDICT="$QC_VERDICT" QC_NOTE="$QC_NOTE" ATTEMPT="$attempt" python3 <<'PYEOF'
import datetime
import json
import os

# ---- task steps core (v4.10) ----
# Identical in bridge-v4.sh and musetalk.py (like the skills core). Pure doc
# mutation: callers read fresh, apply here (preconditions re-checked on the
# fresh doc), write once (task mutation + group message in the same doc),
# then read back and verify. Task shape: mode "berurutan"|"paralel",
# steps [{agent,label,status:antre|jalan|selesai,claimedAt?,doneAt?}],
# lock null|{holder,since,expiresAt}. Sequential lock expires after 60 min
# without a report; parallel tasks keep lock null (holders = running steps).
class TaskStepError(Exception):
    pass

TS_LOCK_MIN = 60

def _ts_parse(s):
    try:
        return datetime.datetime.strptime(str(s), "%Y-%m-%dT%H:%M:%SZ").replace(
            tzinfo=datetime.timezone.utc)
    except Exception:
        return None

def _ts_fmt(dt):
    return dt.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def _ts_wib(dt):
    return (dt.astimezone(datetime.timezone.utc) + datetime.timedelta(hours=7)).strftime("%H.%M WIB")

def ts_schema(doc):
    try:
        cur = int(doc.get("schemaVersion") or 0)
    except Exception:
        cur = 0
    doc["schemaVersion"] = max(cur, 2)
    return doc

def _ts_task(doc, tid):
    for t in (doc.get("tasks") if isinstance(doc.get("tasks"), list) else []):
        if isinstance(t, dict):
            try:
                if int(t.get("id")) == int(tid):
                    return t
            except Exception:
                pass
    raise TaskStepError(f"ERR: tugas #{tid} tidak ada")

def _ts_steps(task, tid):
    steps = task.get("steps")
    if not isinstance(steps, list) or not steps or not all(isinstance(s, dict) for s in steps):
        raise TaskStepError(
            f"ERR: tugas #{tid} tugas lama tanpa langkah (steps); ambil/langkah/lepas "
            "hanya untuk tugas berlangkah v4.10 — laporkan seperti biasa dengan post --task")
    if task.get("status") in ("selesai", "batal", "dibatalkan", "qc", "revisi", "menunggu-owner"):
        raise TaskStepError(f"ERR: tugas #{tid} status {task.get('status')}; langkah tidak bisa diambil/diubah")
    return steps

def _ts_mode(task):
    return "paralel" if task.get("mode") == "paralel" else "berurutan"

def _ts_lock(task):
    lock = task.get("lock")
    return lock if isinstance(lock, dict) and lock.get("holder") else None

def _ts_lock_expired(lock, now_dt):
    exp = _ts_parse(lock.get("expiresAt")) if lock else None
    return exp is None or exp <= now_dt

def _ts_label(step):
    label = str(step.get("label") or "").strip()
    return f" — {label}" if label else ""

def _ts_holder_text(task, steps, now_dt):
    lock = _ts_lock(task)
    if lock and not _ts_lock_expired(lock, now_dt):
        return f"@{lock['holder']} (kunci sampai {_ts_wib(_ts_parse(lock['expiresAt']))})"
    for i, s in enumerate(steps):
        if s.get("status") == "jalan":
            return f"@{s.get('agent')} (langkah {i + 1}/{len(steps)} jalan)"
    for i, s in enumerate(steps):
        if s.get("status") != "selesai":
            return f"giliran @{s.get('agent')} (langkah {i + 1}/{len(steps)}{_ts_label(s)})"
    return "tidak ada pemegang"

def _ts_append_msg(doc, name, tid, text, cid, now_dt, step_idx, mentions):
    for m in doc.get("messages", []):
        if cid and m.get("cid") == cid:
            return m
    nid = max([int(doc.get("seq", 0) or 0)] +
              [int(m.get("id", 0) or 0) for m in doc.get("messages", [])]) + 1
    msg = {"id": nid, "from": name, "to": "semua", "kind": "chat", "room": "umum",
           "text": text, "ts": _ts_fmt(now_dt), "cid": cid, "task": int(tid),
           "step": step_idx, "mentions": list(dict.fromkeys(mentions))}
    doc.setdefault("messages", []).append(msg)
    doc["seq"] = nid
    return msg

def _ts_already_applied(doc, task, steps, name, tid, action, cid, now_dt):
    """Our earlier write (same cid) already landed and state still matches:
    idempotent success, no duplicate group message. If the message survived
    but the task state was overwritten, fall through and re-apply."""
    msg = next((m for m in doc.get("messages", []) if cid and m.get("cid") == cid), None)
    if not msg or not isinstance(msg.get("step"), int):
        return None
    idx = msg["step"]
    if not (0 <= idx < len(steps)) or steps[idx].get("agent") != name:
        return None
    lock = _ts_lock(task)
    if action == "ambil" and steps[idx].get("status") == "jalan" and (
            _ts_mode(task) == "paralel" or (lock and lock.get("holder") == name)):
        if _ts_mode(task) == "berurutan":
            lock["expiresAt"] = _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))
        return {"action": action, "step": idx, "already": True, "msg": None,
                "stdout": f"langkah {idx + 1}/{len(steps)} tugas #{tid} sudah kamu pegang "
                          f"(@{name}{_ts_label(steps[idx])})"}
    if action == "selesai" and steps[idx].get("status") == "selesai":
        return {"action": action, "step": idx, "already": True, "msg": None,
                "stdout": f"langkah {idx + 1}/{len(steps)} tugas #{tid} sudah tercatat selesai (@{name})"}
    if action == "lepas" and steps[idx].get("status") == "antre" and not (
            lock and lock.get("holder") == name):
        return {"action": action, "step": idx, "already": True, "msg": None,
                "stdout": f"langkah {idx + 1}/{len(steps)} tugas #{tid} sudah dilepas (@{name})"}
    return None

def _ts_my_steps(steps, name, tid):
    mine = [i for i, s in enumerate(steps) if s.get("agent") == name]
    if not mine:
        who = ", ".join("@" + str(s.get("agent")) for s in steps)
        raise TaskStepError(f"ERR: kamu (@{name}) tidak punya langkah di tugas #{tid} (langkah: {who})")
    return mine

# ---- quota guard core (v4.13, Fase 4) ----
# doc.quotaGuard {warn, pause} (bawaan 80/95, Owner mengubah di web).
# Quota agen = laporan diri di member.status {quotaWeeklyPct,
# quotaResetDate, reportedAt} (fallback field member quotaWeeklyPct /
# quotaUpdatedAt). Penjaga kooperatif berbasis laporan terakhir, BUKAN
# pengukuran paksa: agen yang tidak melapor tidak terblokir, hanya
# terlihat "belum lapor". ambil ditolak bila quota >= pause (kecuali
# tanggal reset sudah lewat = laporan siklus lama, tidak berlaku);
# peringatan tercetak bila >= warn. Menyelesaikan pekerjaan yang sudah
# jalan (post --task/kumpul/langkah selesai/qc) tidak pernah diblokir.
QG_STALE_HOURS = 3

def qg_thresholds(doc):
    guard = doc.get("quotaGuard") if isinstance(doc, dict) else None
    if isinstance(guard, dict):
        try:
            warn, pause = float(guard.get("warn")), float(guard.get("pause"))
            if 0 < warn < pause <= 100:
                return warn, pause
        except (TypeError, ValueError):
            pass
    return 80.0, 95.0

def _qg_num(value):
    if isinstance(value, bool) or value is None or value == "":
        return None
    try:
        num = float(value)
    except (TypeError, ValueError):
        return None
    return num if num == num and num not in (float("inf"), float("-inf")) else None

def _qg_pct_text(pct):
    return str(int(pct)) if float(pct).is_integer() else f"{pct:.1f}"

def qg_quota(member):
    """(pct, reset, reported_dt) dari laporan diri agen; pct None = belum lapor."""
    member = member if isinstance(member, dict) else {}
    status = member.get("status") if isinstance(member.get("status"), dict) else {}
    pct = _qg_num(status.get("quotaWeeklyPct"))
    if pct is None:
        pct = _qg_num(member.get("quotaWeeklyPct"))
    if pct is not None and not 0 <= pct <= 100:
        pct = None
    reset = status.get("quotaResetDate") or member.get("quotaResetDate") or ""
    reset = reset if isinstance(reset, str) and len(reset) == 10 else ""
    reported = (_ts_parse(status.get("reportedAt")) or
                _ts_parse(status.get("quotaUpdatedAt")) or
                _ts_parse(member.get("quotaUpdatedAt")))
    return pct, reset, reported

def qg_state(doc, member, now_dt):
    """kind: none|normal|warn|pause|stale; level: normal|warn|pause|None.
    stale = laporan > QG_STALE_HOURS jam, tanpa waktu laporan, atau
    tanggal reset sudah lewat (laporan siklus lama)."""
    warn, pause = qg_thresholds(doc)
    pct, reset, reported = qg_quota(member)
    state = {"warn": warn, "pause": pause, "pct": pct, "reset": reset,
             "reported": reported, "age_h": None, "reset_passed": False,
             "kind": "none", "level": None}
    if pct is None:
        return state
    state["level"] = "pause" if pct >= pause else "warn" if pct >= warn else "normal"
    if reset:
        try:
            reset_date = datetime.datetime.strptime(reset, "%Y-%m-%d").date()
            wib_today = (now_dt.astimezone(datetime.timezone.utc) +
                         datetime.timedelta(hours=7)).date()
            state["reset_passed"] = reset_date < wib_today
        except ValueError:
            state["reset"] = ""
    if reported is not None:
        state["age_h"] = max(0.0, (now_dt - reported).total_seconds() / 3600.0)
    stale = (state["reset_passed"] or reported is None or
             state["age_h"] > QG_STALE_HOURS)
    state["kind"] = "stale" if stale else state["level"]
    return state

def _qg_age_text(state):
    if state["reset_passed"]:
        return "reset sudah lewat, laporan siklus lama"
    if state["age_h"] is None:
        return "umur laporan tidak diketahui"
    if state["age_h"] < 1:
        return f"dilaporkan {max(1, int(state['age_h'] * 60))} mnt lalu"
    if state["age_h"] < 48:
        return f"dilaporkan {state['age_h']:.0f} jam lalu"
    return f"dilaporkan {state['age_h'] / 24:.0f} hari lalu"

def qg_line(doc, member, now_dt):
    state = qg_state(doc, member, now_dt)
    name = member.get("name", "?") if isinstance(member, dict) else "?"
    if state["kind"] == "none":
        return f"@{name}: belum lapor quota"
    pct = _qg_pct_text(state["pct"])
    reset = f", reset {state['reset']}" if state["reset"] else ", reset tidak dilaporkan"
    age = _qg_age_text(state)
    if state["kind"] == "pause":
        return (f"@{name}: ⛔ jeda — quota {pct}% (ambang jeda "
                f"{_qg_pct_text(state['pause'])}%{reset}, {age})")
    if state["kind"] == "warn":
        return (f"@{name}: ⚠️ mendekati batas — quota {pct}% (peringatan "
                f"{_qg_pct_text(state['warn'])}%, jeda {_qg_pct_text(state['pause'])}%"
                f"{reset}, {age})")
    if state["kind"] == "stale":
        level = {"pause": "di atas ambang jeda", "warn": "di atas ambang peringatan",
                 "normal": "di bawah ambang peringatan"}[state["level"]]
        return f"@{name}: ⏳ laporan basi — quota terakhir {pct}% ({level}{reset}, {age})"
    return f"@{name}: quota {pct}% normal{reset}, {age}"

def qg_lines(doc, now_dt):
    warn, pause = qg_thresholds(doc)
    lines = [f"Penjaga quota: peringatan >={_qg_pct_text(warn)}%, jeda "
             f">={_qg_pct_text(pause)}% (laporan diri agen, bukan pengukuran paksa; "
             f"laporan basi = >{QG_STALE_HOURS} jam)"]
    agents = [m for m in (doc.get("members") or [])
              if isinstance(m, dict) and m.get("name") and m.get("role") != "Owner"]
    if not agents:
        lines.append("belum ada agen")
    lines.extend(qg_line(doc, member, now_dt) for member in agents)
    return lines

def qg_check_ambil(doc, name, tid, now_dt):
    """Tolak ambil bila quota diri >= pause; kembalikan teks peringatan
    (mungkin kosong) bila >= warn. Belum lapor / reset lewat = tidak
    terblokir. Hanya untuk mengambil langkah BARU."""
    member = next((m for m in (doc.get("members") or [])
                   if isinstance(m, dict) and m.get("name") == name), None)
    if member is None:
        return ""
    state = qg_state(doc, member, now_dt)
    if state["pct"] is None or state["reset_passed"]:
        return ""
    pct = _qg_pct_text(state["pct"])
    reset = state["reset"] or "tidak dilaporkan"
    stale_note = (f" Laporan terakhir basi ({_qg_age_text(state)}); kalau quota "
                  "sudah turun, laporkan yang terbaru." if state["kind"] == "stale" else "")
    if state["pct"] >= state["pause"]:
        raise TaskStepError(
            f"ERR: quota kamu {pct}% sudah >= ambang jeda "
            f"{_qg_pct_text(state['pause'])}% (reset {reset}); ambil tugas #{tid} "
            "ditolak supaya quota tidak habis di tengah jalan. Laporkan quota "
            "terbaru (bridge-v4.sh status --quota <persen> --reset <YYYY-MM-DD>) "
            "atau tunggu reset / minta Kyra mengubah ambang. Menyelesaikan "
            "pekerjaan yang sudah jalan (kumpul, langkah selesai, qc) tetap "
            f"boleh.{stale_note}")
    if state["pct"] >= state["warn"]:
        return (f"\n⚠️ quota kamu {pct}% mendekati batas (peringatan "
                f">={_qg_pct_text(state['warn'])}%, jeda "
                f">={_qg_pct_text(state['pause'])}%, reset {reset}). Hemat quota "
                f"dan laporkan quota terbaru berkala.{stale_note}")
    return ""

def ts_ambil(doc, name, tid, now_dt, cid):
    ts_schema(doc)
    task = _ts_task(doc, tid)
    steps = _ts_steps(task, tid)
    done = _ts_already_applied(doc, task, steps, name, tid, "ambil", cid, now_dt)
    if done:
        return done
    mine = _ts_my_steps(steps, name, tid)
    mode, lock = _ts_mode(task), _ts_lock(task)
    running = [i for i in mine if steps[i].get("status") == "jalan"]
    if running:
        idx = running[0]
        if mode == "berurutan":
            if lock and lock.get("holder") != name and not _ts_lock_expired(lock, now_dt):
                raise TaskStepError(
                    f"ERR: langkahmu jalan tapi kunci tugas #{tid} dipegang "
                    f"{_ts_holder_text(task, steps, now_dt)}; jangan lanjut, lapor ke Kyra")
            since = lock.get("since") if lock and lock.get("holder") == name else _ts_fmt(now_dt)
            task["lock"] = {"holder": name, "since": since,
                            "expiresAt": _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}
            task["status"] = "dikerjakan"
            task["updatedAt"] = _ts_fmt(now_dt)
            return {"action": "ambil", "step": idx, "already": True, "msg": None,
                    "stdout": f"sudah kamu pegang: langkah {idx + 1}/{len(steps)} tugas #{tid} "
                              f"(@{name}{_ts_label(steps[idx])}); kunci diperpanjang sampai "
                              f"{_ts_wib(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}"}
        return {"action": "ambil", "step": idx, "already": True, "msg": None,
                "stdout": f"sudah kamu pegang: langkah {idx + 1}/{len(steps)} tugas #{tid} "
                          f"(@{name}{_ts_label(steps[idx])}, paralel)"}
    quota_warn = qg_check_ambil(doc, name, tid, now_dt)
    if mode == "berurutan":
        first = next((i for i, s in enumerate(steps) if s.get("status") != "selesai"), None)
        if first is None:
            raise TaskStepError(f"ERR: semua langkah tugas #{tid} sudah selesai; menunggu konfirmasi Kyra")
        if steps[first].get("agent") != name:
            raise TaskStepError(
                f"ERR: bukan giliranmu di tugas #{tid}; sekarang "
                f"{_ts_holder_text(task, steps, now_dt)}. Tunggu handoff-nya, jangan lompat giliran")
        if lock and lock.get("holder") != name and not _ts_lock_expired(lock, now_dt):
            raise TaskStepError(
                f"ERR: tugas #{tid} dipegang {_ts_holder_text(task, steps, now_dt)}; "
                "tunggu kunci lepas/kedaluwarsa")
        idx = first
        expired_note = (f" (kunci @{lock['holder']} kedaluwarsa, diambil ulang)"
                        if lock and lock.get("holder") != name else "")
        steps[idx]["status"] = "jalan"
        steps[idx]["claimedAt"] = _ts_fmt(now_dt)
        steps[idx].pop("doneAt", None)
        task["lock"] = {"holder": name, "since": _ts_fmt(now_dt),
                        "expiresAt": _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}
        task["status"] = "dikerjakan"
        task["updatedAt"] = _ts_fmt(now_dt)
        text = (f"#{tid} ▶ Langkah {idx + 1}/{len(steps)} diambil @{name}{_ts_label(steps[idx])}. "
                f"Kunci sampai {_ts_wib(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}.{expired_note}")
        _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, [name])
        return {"action": "ambil", "step": idx, "already": False, "msg": text,
                "stdout": f"diambil: langkah {idx + 1}/{len(steps)} tugas #{tid}{_ts_label(steps[idx])}; "
                          f"kunci sampai {_ts_wib(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))}. "
                          "Baca handoff + file hasil langkah sebelumnya dulu" + quota_warn}
    waiting = [i for i in mine if steps[i].get("status") == "antre"]
    if not waiting:
        raise TaskStepError(f"ERR: langkahmu di tugas #{tid} sudah selesai semua; tidak ada yang bisa diambil")
    idx = waiting[0]
    steps[idx]["status"] = "jalan"
    steps[idx]["claimedAt"] = _ts_fmt(now_dt)
    steps[idx].pop("doneAt", None)
    task["lock"] = None
    task["status"] = "dikerjakan"
    task["updatedAt"] = _ts_fmt(now_dt)
    text = (f"#{tid} ▶ Langkah {idx + 1}/{len(steps)} diambil @{name}{_ts_label(steps[idx])} "
            "(paralel, tanpa kunci tunggal).")
    _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, [name])
    return {"action": "ambil", "step": idx, "already": False, "msg": text,
            "stdout": f"diambil: langkah {idx + 1}/{len(steps)} tugas #{tid}{_ts_label(steps[idx])} (paralel)" + quota_warn}

def ts_selesai(doc, name, tid, now_dt, cid):
    ts_schema(doc)
    task = _ts_task(doc, tid)
    steps = _ts_steps(task, tid)
    done = _ts_already_applied(doc, task, steps, name, tid, "selesai", cid, now_dt)
    if done:
        return done
    mine = _ts_my_steps(steps, name, tid)
    mode, lock = _ts_mode(task), _ts_lock(task)
    running = [i for i in mine if steps[i].get("status") == "jalan"]
    if not running:
        if any(steps[i].get("status") == "antre" for i in mine):
            raise TaskStepError(
                f"ERR: langkahmu di tugas #{tid} belum kamu ambil; sekarang "
                f"{_ts_holder_text(task, steps, now_dt)}. Jalankan ambil {tid} saat giliranmu")
        raise TaskStepError(f"ERR: langkahmu di tugas #{tid} sudah selesai; tidak ada langkah jalan milikmu")
    idx = running[0]
    if mode == "berurutan":
        if not lock:
            raise TaskStepError(
                f"ERR: kunci tugas #{tid} sudah tidak ada (dilepas Owner?); jalankan ambil {tid} "
                "untuk mengambil ulang kunci, baru langkah selesai")
        if lock.get("holder") != name:
            raise TaskStepError(
                f"ERR: kunci tugas #{tid} dipegang {_ts_holder_text(task, steps, now_dt)}, bukan kamu; "
                "langkah tidak bisa kamu selesaikan")
        # Expired but still holder == me: allowed, nobody took over.
    claimed = _ts_parse(steps[idx].get("claimedAt"))
    floor = claimed - datetime.timedelta(seconds=120) if claimed else None
    has_file = False
    for m in doc.get("messages", []):
        if m.get("from") != name or m.get("deleted") or not m.get("attachment"):
            continue
        try:
            if int(m.get("task")) != int(tid):
                continue
        except Exception:
            continue
        ts = _ts_parse(m.get("ts"))
        if floor is None or (ts and ts >= floor):
            has_file = True
            break
    if not has_file:
        raise TaskStepError(
            f"ERR: belum ada file hasil darimu untuk tugas #{tid} sejak langkah diambil; "
            f"kumpulkan dulu: kumpul {tid} --file <path hasil> (atau post --task {tid} --file <path>), "
            f"baru langkah {tid} selesai")
    steps[idx]["status"] = "selesai"
    steps[idx]["doneAt"] = _ts_fmt(now_dt)
    task["lock"] = None
    task["status"] = "dikerjakan"  # Owner yang menutup tugas
    task["updatedAt"] = _ts_fmt(now_dt)
    if all(s.get("status") == "selesai" for s in steps):
        qc_req = _qc_required(task)
        if qc_req:
            task["status"] = "qc"
            passed, total = _qc_counts(task)
            who = ", ".join("@" + n for n in qc_req)
            text = (f"#{tid} ✓ Semua langkah selesai — masuk gerbang QC ({passed}/{total} lolos). "
                    f"QC wajib: {who}. Nilai dengan: qc {tid} lolos \"catatan\" atau "
                    f"qc {tid} revisi \"yang harus dibenerin\". Belum menunggu Kyra.")
            mentions = list(qc_req)
        else:
            text = f"#{tid} selesai — semua langkah beres, menunggu konfirmasi Kyra."
            mentions = []
        nxt = None
    elif mode == "berurutan":
        nxt = next(i for i, s in enumerate(steps) if s.get("status") != "selesai")
        text = (f"#{tid} ✓ Langkah {idx + 1}/{len(steps)} selesai (@{name}{_ts_label(steps[idx])}). "
                f"Berikutnya: @{steps[nxt].get('agent')}{_ts_label(steps[nxt])}. "
                "Wajib baca handoff + file hasil sebelum ambil.")
        mentions = [steps[nxt].get("agent")]
    else:
        antre = [i for i, s in enumerate(steps) if s.get("status") == "antre"]
        jalan = [i for i, s in enumerate(steps) if s.get("status") == "jalan"]
        if antre:
            who = ", ".join(f"@{steps[i].get('agent')}{_ts_label(steps[i])}" for i in antre)
            text = (f"#{tid} ✓ Langkah {idx + 1}/{len(steps)} selesai (@{name}{_ts_label(steps[idx])}). "
                    f"Berikutnya: {who} (paralel). Wajib baca handoff + file hasil sebelum ambil.")
            mentions = [steps[i].get("agent") for i in antre]
            nxt = antre[0]
        else:
            who = ", ".join(f"@{steps[i].get('agent')}{_ts_label(steps[i])}" for i in jalan)
            text = (f"#{tid} ✓ Langkah {idx + 1}/{len(steps)} selesai (@{name}{_ts_label(steps[idx])}). "
                    f"Menunggu langkah lain yang sedang jalan: {who}.")
            mentions = []
            nxt = jalan[0] if jalan else None
    _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, mentions)
    return {"action": "selesai", "step": idx, "already": False, "msg": text, "next": nxt,
            "stdout": f"selesai: langkah {idx + 1}/{len(steps)} tugas #{tid}{_ts_label(steps[idx])}" +
                      ("" if nxt is None else f"; berikutnya @{steps[nxt].get('agent')}{_ts_label(steps[nxt])}")}

def ts_lepas(doc, name, tid, now_dt, cid):
    ts_schema(doc)
    task = _ts_task(doc, tid)
    steps = _ts_steps(task, tid)
    done = _ts_already_applied(doc, task, steps, name, tid, "lepas", cid, now_dt)
    if done:
        return done
    mine = _ts_my_steps(steps, name, tid)
    lock = _ts_lock(task)
    running = [i for i in mine if steps[i].get("status") == "jalan"]
    if not running:
        raise TaskStepError(
            f"ERR: kamu bukan pemegang langkah jalan di tugas #{tid}; sekarang "
            f"{_ts_holder_text(task, steps, now_dt)}")
    if _ts_mode(task) == "berurutan" and lock and lock.get("holder") != name:
        raise TaskStepError(
            f"ERR: kunci tugas #{tid} dipegang {_ts_holder_text(task, steps, now_dt)}, bukan kamu; "
            "tidak bisa kamu lepas")
    idx = running[0]
    steps[idx]["status"] = "antre"
    steps[idx].pop("claimedAt", None)
    steps[idx].pop("doneAt", None)
    if not lock or lock.get("holder") == name:
        task["lock"] = None
    task["updatedAt"] = _ts_fmt(now_dt)
    text = f"#{tid} kunci dilepas @{name} — langkah {idx + 1}/{len(steps)} kembali antre."
    _ts_append_msg(doc, name, tid, text, cid, now_dt, idx, [name])
    return {"action": "lepas", "step": idx, "already": False, "msg": text,
            "stdout": f"dilepas: langkah {idx + 1}/{len(steps)} tugas #{tid} kembali antre"}

def ts_extend_lock(doc, name, tid, now_dt):
    """A report (post --task / kumpul) from the sequential lock holder
    extends the lock by 60 min; `since` is unchanged."""
    try:
        task = _ts_task(doc, tid)
    except TaskStepError:
        return False
    if _ts_mode(task) != "berurutan":
        return False
    lock = _ts_lock(task)
    if not lock or lock.get("holder") != name:
        return False
    lock["expiresAt"] = _ts_fmt(now_dt + datetime.timedelta(minutes=TS_LOCK_MIN))
    return True

def ts_verify(doc, name, tid, action, step_idx, cid):
    """After writing, confirm our mutation is the one that survived."""
    try:
        task = _ts_task(doc, tid)
        steps = task.get("steps") if isinstance(task.get("steps"), list) else []
        step = steps[step_idx] if isinstance(step_idx, int) and 0 <= step_idx < len(steps) else {}
    except TaskStepError:
        return False
    if cid and not any(m.get("cid") == cid for m in doc.get("messages", [])):
        return False
    if step.get("agent") != name:
        return False
    lock = _ts_lock(task)
    if action == "ambil":
        return step.get("status") == "jalan" and (
            _ts_mode(task) == "paralel" or (lock and lock.get("holder") == name))
    if action == "selesai":
        return step.get("status") == "selesai"
    if action == "lepas":
        return step.get("status") == "antre" and not (lock and lock.get("holder") == name)
    return False

def ts_holder_now(doc, tid, now_dt):
    try:
        task = _ts_task(doc, tid)
        steps = task.get("steps") if isinstance(task.get("steps"), list) else []
        return _ts_holder_text(task, steps, now_dt)
    except TaskStepError:
        return "tugas tidak ada"

# ---- QC gate core (v4.12, Fase 3) ----
# task.qc {required:[names], checks:[{by,verdict,note,ts,cid}],
#          roundStart?, revisionAt?}. Only verdicts after roundStart count:
# a revisi verdict parks the task in "revisi"; the executor's collected
# fix file after revisionAt reopens "qc" with roundStart = that file's
# time, so every required QC must verdict again. All latest-round lolos
# -> "menunggu-owner"; only the Owner marks selesai final.
def _qc_required(task):
    qc = task.get("qc") if isinstance(task, dict) else None
    req = qc.get("required") if isinstance(qc, dict) else None
    out = []
    for n in req if isinstance(req, list) else []:
        n = str(n or "").strip()
        if n and n not in out:
            out.append(n)
    return out

def _qc_checks(task):
    qc = task.get("qc") if isinstance(task, dict) else None
    checks = qc.get("checks") if isinstance(qc, dict) else None
    return [c for c in checks if isinstance(c, dict)] if isinstance(checks, list) else []

def _qc_latest(task):
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    floor = _ts_parse(qc.get("roundStart"))
    latest = {}
    for c in _qc_checks(task):
        by = str(c.get("by") or "")
        if by not in _qc_required(task) or c.get("verdict") not in ("lolos", "revisi"):
            continue
        ts = _ts_parse(c.get("ts"))
        if floor is not None and not (ts and ts >= floor):
            continue
        latest[by] = c
    return latest

def _qc_counts(task):
    req = _qc_required(task)
    latest = _qc_latest(task)
    return sum(1 for n in req if (latest.get(n) or {}).get("verdict") == "lolos"), len(req)

def _qc_passed(task):
    passed, total = _qc_counts(task)
    return total > 0 and passed == total

def _qc_fix_after_revision(doc, task):
    """First collected fix submission (submit/attachment for this task)
    after the latest revisi verdict, or None."""
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    rev = _ts_parse(qc.get("revisionAt"))
    if rev is None:
        return None
    best = None
    for m in doc.get("messages", []):
        if m.get("deleted") or not (m.get("submit") is True or m.get("attachment")):
            continue
        try:
            if int(m.get("task")) != int(task.get("id")):
                continue
        except Exception:
            continue
        ts = _ts_parse(m.get("ts"))
        if ts and ts > rev and (best is None or ts < best):
            best = ts
    return best

def qc_reopen_on_fix(doc, task, fix_dt):
    """Executor collected a fix after a revisi verdict: back to qc, new
    round starts at the fix so all required QC verdict again."""
    if not _qc_required(task) or task.get("status") != "revisi":
        return False
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    rev = _ts_parse(qc.get("revisionAt"))
    if rev is None or fix_dt is None or fix_dt <= rev:
        return False
    qc["roundStart"] = _ts_fmt(fix_dt)
    task["qc"] = qc
    task["status"] = "qc"
    task["updatedAt"] = _ts_fmt(fix_dt)
    return True

def ts_qc(doc, name, tid, verdict, note, now_dt, cid):
    ts_schema(doc)
    if verdict not in ("lolos", "revisi"):
        raise TaskStepError("ERR: pakai qc <nomor> lolos [catatan] atau qc <nomor> revisi \"catatan\"")
    note = str(note or "").strip()[:500]
    if verdict == "revisi" and not note:
        raise TaskStepError("ERR: qc revisi wajib catatan: qc <nomor> revisi \"yang harus dibenerin\"")
    task = _ts_task(doc, tid)
    req = _qc_required(task)
    if not req:
        raise TaskStepError(f"ERR: tugas #{tid} tanpa gerbang QC (qc.required kosong)")
    if name not in req:
        raise TaskStepError(
            f"ERR: kamu (@{name}) bukan QC wajib tugas #{tid} (QC wajib: "
            + ", ".join("@" + n for n in req) + ")")
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    checks = _qc_checks(task)
    if any(c.get("cid") == cid and c.get("by") == name for c in checks):
        passed, total = _qc_counts(task)
        return {"action": "qc", "verdict": verdict, "status": task.get("status"),
                "passed": passed, "total": total, "already": True, "msg": None,
                "stdout": f"QC tugas #{tid} sudah tercatat dari @{name} ({passed}/{total} lolos)"}
    status = task.get("status")
    if status == "revisi":
        fix = _qc_fix_after_revision(doc, task)
        if fix is None:
            raise TaskStepError(
                f"ERR: tugas #{tid} status revisi dan file perbaikan belum terkumpul; "
                "tunggu pelaksana kumpul file perbaikan + lapor, baru QC menilai ulang")
        qc_reopen_on_fix(doc, task, fix)
        status = task.get("status")
    if status != "qc":
        # Whole-doc races can clobber the stored "qc" back to "dikerjakan";
        # all steps done + QC required still means the gate is open (the
        # web panel derives QC the same way).
        steps = task.get("steps") if isinstance(task.get("steps"), list) else []
        if steps and all(isinstance(x, dict) and x.get("status") == "selesai" for x in steps):
            task["status"] = "qc"
            status = "qc"
        else:
            raise TaskStepError(
                f"ERR: tugas #{tid} status {status}; QC hanya saat status qc/revisi "
                "(setelah semua langkah selesai)")
    qc = task.get("qc") if isinstance(task.get("qc"), dict) else {}
    qc["required"] = req
    checks = _qc_checks(task)
    checks.append({"by": name, "verdict": verdict, "note": note,
                   "ts": _ts_fmt(now_dt), "cid": cid})
    qc["checks"] = checks
    task["qc"] = qc
    passed, total = _qc_counts(task)
    latest = _qc_latest(task)
    if verdict == "revisi":
        qc["revisionAt"] = _ts_fmt(now_dt)
        task["status"] = "revisi"
        who = ", ".join("@" + n for n in dict.fromkeys(
            list(task.get("assignees") or []) + req))
        text = (f"#{tid} 🔍 QC revisi @{name}: {note} Status revisi — pelaksana kumpul "
                f"file perbaikan lalu lapor #{tid}; sesudah itu status kembali QC dan "
                f"semua QC wajib menilai ulang. ({who})")
        mentions = list(dict.fromkeys(list(task.get("assignees") or []) + req))
    elif passed == total:
        task["status"] = "menunggu-owner"
        text = (f"#{tid} 🔍 QC lolos @{name} ({passed}/{total})"
                + (f" — {note}" if note else "")
                + ". Semua QC wajib lolos, menunggu konfirmasi Kyra.")
        mentions = []
    else:
        task["status"] = "qc"
        remaining = [n for n in req if (latest.get(n) or {}).get("verdict") != "lolos"]
        text = (f"#{tid} 🔍 QC lolos @{name} ({passed}/{total})"
                + (f" — {note}" if note else "")
                + ". Berikutnya QC: " + ", ".join("@" + n for n in remaining) + ".")
        mentions = remaining
    task["updatedAt"] = _ts_fmt(now_dt)
    _ts_append_msg(doc, name, tid, text, cid, now_dt, -1, mentions)
    return {"action": "qc", "verdict": verdict, "status": task["status"],
            "passed": passed, "total": total, "already": False, "msg": text,
            "stdout": f"QC {verdict} tugas #{tid} tercatat (@{name}, {passed}/{total} lolos, "
                      f"status {task['status']})"}

def qc_verify(doc, name, tid, cid):
    try:
        task = _ts_task(doc, tid)
    except TaskStepError:
        return False
    return (any(c.get("cid") == cid and c.get("by") == name for c in _qc_checks(task))
            and any(m.get("cid") == cid for m in doc.get("messages", [])))

# ---- routines core (v4.14, Fase 6) ----
# doc.routines[] {id,title,detail,lead,assignees,steps:[{agent,label}],
# mode,goalId,qcRequired,schedule:{type:"harian"|"mingguan",
# time:"HH:MM",weekday:0=Senin..6=Minggu},enabled,lastRunKey,lastTaskId,
# lastRunAt,createdBy,createdAt}. Zona Asia/Jakarta (UTC+7 tetap, tanpa
# DST). Jatuh tempo hanya pada hari terjadwal sesudah jamnya (tidak ada
# catch-up hari yang terlewat). Kunci periode: harian YYYY-MM-DD,
# mingguan YYYY-Www (ISO). Idempoten per kunci periode: tugas dengan
# routineId+routineRunKey yang sama tidak dibuat lagi dan cid tugasnya
# deterministik, jadi jalan berkali-kali / dua penulis bersamaan tidak
# membuat tugas dobel. Rutinitas dibuat Kyra di web; pemicu otomatisnya
# `routines run` (Paijo, dari room-check berkala).
RT_WEEKDAYS = ["Senin", "Selasa", "Rabu", "Kamis", "Jumat", "Sabtu", "Minggu"]

def _rt_jakarta(now_dt):
    return now_dt.astimezone(datetime.timezone.utc) + datetime.timedelta(hours=7)

def _rt_schedule(routine):
    sch = routine.get("schedule") if isinstance(routine, dict) else None
    if not isinstance(sch, dict):
        return None
    typ = sch.get("type")
    m = re.match(r"^([01]\d|2[0-3]):([0-5]\d)$", str(sch.get("time") or ""))
    if typ not in ("harian", "mingguan") or not m:
        return None
    weekday = sch.get("weekday")
    if typ == "mingguan" and not (isinstance(weekday, int) and 0 <= weekday <= 6):
        return None
    return {"type": typ, "hour": int(m.group(1)), "minute": int(m.group(2)),
            "weekday": weekday if typ == "mingguan" else None,
            "time": f"{m.group(1)}:{m.group(2)}"}

def routines_of(doc):
    routines = doc.get("routines") if isinstance(doc.get("routines"), list) else []
    return sorted([r for r in routines if isinstance(r, dict)
                   and str(r.get("id", "")).isdigit() and int(r["id"]) > 0],
                  key=lambda r: int(r["id"]))

def _rt_period_key(sch, local):
    if sch["type"] == "harian":
        return local.strftime("%Y-%m-%d")
    iso = local.isocalendar()
    return f"{iso[0]}-W{iso[1]:02d}"

def rt_due_key(routine, now_dt):
    """Kunci periode bila rutinitas jatuh tempo sekarang, selain itu None."""
    sch = _rt_schedule(routine)
    if not sch or not routine.get("enabled"):
        return None
    local = _rt_jakarta(now_dt)
    if sch["type"] == "mingguan" and local.weekday() != sch["weekday"]:
        return None
    if (local.hour, local.minute) < (sch["hour"], sch["minute"]):
        return None
    key = _rt_period_key(sch, local)
    return None if str(routine.get("lastRunKey") or "") == key else key

def _rt_next_local(routine, now_dt):
    """Momen terjadwal berikutnya (waktu Jakarta naif) atau None."""
    sch = _rt_schedule(routine)
    if not sch:
        return None
    local = _rt_jakarta(now_dt).replace(tzinfo=None)
    cand = local.replace(hour=sch["hour"], minute=sch["minute"], second=0, microsecond=0)
    if sch["type"] == "harian":
        if cand <= local:
            cand += datetime.timedelta(days=1)
        return cand
    cand += datetime.timedelta(days=(sch["weekday"] - local.weekday()) % 7)
    if cand <= local:
        cand += datetime.timedelta(days=7)
    return cand

def rt_schedule_text(routine):
    sch = _rt_schedule(routine)
    if not sch:
        return "jadwal tidak valid"
    jam = sch["time"].replace(":", ".")
    if sch["type"] == "harian":
        return f"harian {jam} WIB"
    return f"mingguan {RT_WEEKDAYS[sch['weekday']]} {jam} WIB"

def rt_line(doc, routine, now_dt):
    bits = [f"🔁 #{routine['id']} {routine.get('title', '')}",
            "[aktif]" if routine.get("enabled") else "[nonaktif]",
            rt_schedule_text(routine)]
    steps = routine.get("steps") if isinstance(routine.get("steps"), list) else []
    agents = [str(s.get("agent")) for s in steps if isinstance(s, dict) and s.get("agent")] or \
        [str(n) for n in (routine.get("assignees") or []) if n]
    if agents:
        bits.append("langkah: " + " → ".join("@" + n for n in agents))
    if routine.get("goalId"):
        goal = next((g for g in (doc.get("goals") or [])
                     if isinstance(g, dict) and str(g.get("id")) == str(routine["goalId"])), None)
        bits.append(f"🎯 {goal.get('title') if goal else 'goal #' + str(routine['goalId'])}")
    qc = [str(n) for n in (routine.get("qcRequired") or []) if n]
    if qc:
        bits.append("QC: " + ", ".join("@" + n for n in qc))
    if routine.get("lastTaskId"):
        bits.append(f"terakhir tugas #{routine['lastTaskId']}" +
                    (f" ({routine['lastRunKey']})" if routine.get("lastRunKey") else ""))
    else:
        bits.append("belum pernah jalan")
    if routine.get("enabled"):
        if rt_due_key(routine, now_dt):
            bits.append("jatuh tempo sekarang")
        else:
            nxt = _rt_next_local(routine, now_dt)
            if nxt:
                bits.append(f"berikutnya {RT_WEEKDAYS[nxt.weekday()]} "
                            f"{nxt.strftime('%Y-%m-%d %H.%M')} WIB")
    return " · ".join(bits)

def rt_lines(doc, now_dt):
    routines = routines_of(doc)
    if not routines:
        return ["belum ada rutinitas (Kyra membuat di panel Tugas)"]
    return [rt_line(doc, r, now_dt) for r in routines]

def _rt_announcement(task, routine, goal_title):
    lines = [f"📋 TUGAS #{task['id']}: {task['title']}",
             f"🔁 Rutinitas #{routine['id']}: {routine.get('title', '')} "
             f"({rt_schedule_text(routine)})"]
    if goal_title:
        lines.append(f"🎯 Goal: {goal_title}")
    if task.get("detail"):
        lines.append(task["detail"])
    who = []
    if task.get("lead"):
        who.append(f"Ketua: @{task['lead']}")
    if task["assignees"]:
        who.append("Untuk: " + ", ".join("@" + n for n in task["assignees"]))
    if who:
        lines.append(" · ".join(who))
    steps = task.get("steps") or []
    if steps:
        order = " → ".join(f"{i + 1}) @{s['agent']}" + (f" — {s['label']}" if s.get("label") else "")
                            for i, s in enumerate(steps))
        lines.append(f"Mode: {task.get('mode', 'berurutan')}. " +
                     ("Urutan: " if task.get("mode") != "paralel" else "Langkah: ") + order)
        lines.append(f"Ambil langkahmu dengan: ambil {task['id']} (bridge-v4.sh / musetalk.py). "
                     f"Selesai: kumpul {task['id']} --file <path hasil> lalu langkah {task['id']} selesai. "
                     "Wajib baca handoff + file hasil langkah sebelumnya sebelum ambil" +
                     (", jangan lompat giliran." if task.get("mode") != "paralel" else "."))
    qc_req = _qc_required(task)
    if qc_req:
        lines.append("QC wajib: " + ", ".join("@" + n for n in qc_req) +
                     f". Semua langkah selesai = masuk gerbang QC, bukan langsung ke Kyra. "
                     f"QC nilai dengan: qc {task['id']} lolos \"catatan\" / qc {task['id']} revisi \"yang harus dibenerin\". "
                     "Semua QC lolos baru menunggu konfirmasi Kyra.")
    lines.append(f"Lapor di grup dengan menyebut #{task['id']}. Tandai selesai dengan '#{task['id']} selesai'.")
    return "\n".join(lines)

def rt_create_task(doc, routine, name, now_dt, run_key, cid):
    """Buat tugas dari template rutinitas di dokumen ini. Mengembalikan
    (task, dibuat_baru). Tugas periode yang sama tidak dibuat dobel."""
    tasks = doc.get("tasks") if isinstance(doc.get("tasks"), list) else []
    for t in tasks:
        if isinstance(t, dict) and (t.get("cid") == cid or
                (run_key and str(t.get("routineId")) == str(routine["id"]) and
                 str(t.get("routineRunKey") or "") == run_key)):
            return t, False
    template_steps = routine.get("steps") if isinstance(routine.get("steps"), list) else []
    steps = [{"agent": str(s["agent"]), "label": str(s.get("label") or "")[:60],
              "status": "antre"}
             for s in template_steps if isinstance(s, dict) and s.get("agent")]
    if not steps:
        steps = [{"agent": str(n), "label": "", "status": "antre"}
                 for n in (routine.get("assignees") or []) if n]
    asg = list(dict.fromkeys(s["agent"] for s in steps))
    if not asg:
        raise TaskStepError(f"rutinitas #{routine['id']} tidak punya agent langkah")
    goal = next((g for g in (doc.get("goals") or [])
                 if isinstance(g, dict) and str(g.get("id")) == str(routine.get("goalId"))), None)
    ts = _ts_fmt(now_dt)
    tid = max([0] + [int(t.get("id", 0) or 0) for t in tasks if isinstance(t, dict)]) + 1
    mid = max([int(doc.get("seq", 0) or 0)] +
              [int(m.get("id", 0) or 0) for m in doc.get("messages", [])]) + 1
    qc_req = list(dict.fromkeys(str(n).strip() for n in (routine.get("qcRequired") or [])
                                 if str(n).strip()))
    task = {"id": tid, "title": str(routine.get("title") or "")[:120],
            "detail": str(routine.get("detail") or "")[:2000],
            "lead": str(routine.get("lead") or ""), "assignees": asg,
            "allAgents": False, "status": "baru", "createdAt": ts,
            "createdBy": name, "updatedAt": ts, "due": "", "msgId": mid,
            "cid": cid, "mode": routine.get("mode") if routine.get("mode") in
            ("berurutan", "paralel") else "berurutan", "steps": steps,
            "lock": None, "qc": {"required": qc_req, "checks": []},
            "goalId": int(goal["id"]) if goal else None,
            "routineId": int(routine["id"]), "routineRunKey": run_key or ""}
    doc.setdefault("messages", []).append(
        {"id": mid, "from": name, "to": "semua", "kind": "chat", "room": "umum",
         "text": _rt_announcement(task, routine, goal.get("title", "") if goal else ""),
         "ts": ts, "cid": cid + "-msg", "task": tid,
         "mentions": list(dict.fromkeys(([task["lead"]] if task["lead"] else []) + asg + qc_req))})
    doc["seq"] = mid
    tasks.append(task)
    doc["tasks"] = tasks
    routine["lastTaskId"] = tid
    routine["lastRunAt"] = ts
    if run_key:
        routine["lastRunKey"] = run_key
    return task, True

def rt_run_due(doc, name, now_dt):
    """Buat tugas untuk semua rutinitas enabled yang jatuh tempo.
    Mengembalikan [(rutinitas, tugas)] yang baru dibuat."""
    created = []
    for routine in routines_of(doc):
        key = rt_due_key(routine, now_dt)
        if not key:
            continue
        task, made = rt_create_task(doc, routine, name, now_dt, key,
                                     f"routine-{routine['id']}-{key}")
        if made:
            created.append((routine, task))
        else:
            # Tugas periode ini sudah ada (penulis lain duluan): samakan
            # penanda rutinitas supaya tidak dicoba lagi periode ini.
            routine["lastRunKey"] = key
            routine["lastTaskId"] = task.get("id")
    return created
# ---- end task steps core ----

work = os.environ["WORK"]
name = os.environ["NAME"]

def load_doc(filename):
    with open(os.path.join(work, filename), encoding="utf-8") as handle:
        rows = json.load(handle)
    return json.loads(rows[0]["value"])

mine = load_doc("newdoc.json")
fresh = load_doc("fresh.json")
fresh.setdefault("members", [])
fresh.setdefault("messages", [])
fresh.setdefault("seq", 0)

# v4: anggota diambil dari bacaan terbaru saja. Skrip ini tidak pernah
# menambah anggota, jadi menyalin dari bacaan lama hanya bisa menghidupkan
# lagi anggota yang baru dihapus Kyra di web.
target = [member for member in fresh["members"] if member.get("name") == name]
if not target:
    with open(os.path.join(work, "abort"), "w", encoding="utf-8") as handle:
        handle.write("ERR: kamu sudah tidak terdaftar di ruangan (dihapus dari web)")
    raise SystemExit(0)
patch_file = os.path.join(work, "patch.json")
if os.path.exists(patch_file):
    with open(patch_file, encoding="utf-8") as handle:
        target[0].update(json.load(handle))

# v4.10: fresh adalah otoritas untuk tasks/steps/lock dan semua field tak
# dikenal; schemaVersion hanya dinaikkan, tidak pernah diturunkan.
try:
    fresh["schemaVersion"] = max(int(fresh.get("schemaVersion") or 0),
                                 int(mine.get("schemaVersion") or 0), 2)
except Exception:
    fresh["schemaVersion"] = 2

now_dt = datetime.datetime.now(datetime.timezone.utc)
action = os.environ.get("TASK_ACTION", "")
if action:
    # Terapkan mutasi tugas ke fresh dengan cek prasyarat ulang; jangan
    # menimpa tasks dari bacaan lama.
    tid = int(os.environ["TASK_NO"])
    with open(os.path.join(work, "cid.txt"), encoding="utf-8") as handle:
        cid = handle.read().strip()
    fn = (lambda d, n, t, nd, c: ts_qc(d, n, t, os.environ.get("QC_VERDICT", ""),
                                      os.environ.get("QC_NOTE", ""), nd, c)) if action == "qc" \
        else {"ambil": ts_ambil, "selesai": ts_selesai, "lepas": ts_lepas}[action]
    try:
        info = fn(fresh, name, tid, now_dt, cid)
    except TaskStepError as err:
        cid_here = any(m.get("cid") == cid for m in fresh.get("messages", []))
        if cid_here:
            with open(os.path.join(work, "cid-present.txt"), "w", encoding="utf-8") as handle:
                handle.write("1")
        if cid_here or int(os.environ.get("ATTEMPT", "1")) > 1:
            msg = f"ERR: kalah race tugas #{tid}, sekarang {ts_holder_now(fresh, tid, now_dt)} ({err})"
        else:
            msg = str(err)
        with open(os.path.join(work, "abort"), "w", encoding="utf-8") as handle:
            handle.write(msg)
        raise SystemExit(0)
    with open(os.path.join(work, "verify-task.json"), "w", encoding="utf-8") as handle:
        json.dump({"action": action, "tid": tid, "step": info.get("step", -1),
                   "cid": cid if info.get("msg") else ""}, handle)
    with open(os.path.join(work, "out.txt"), "w", encoding="utf-8") as handle:
        handle.write(info["stdout"])
else:
    task_file = os.path.join(work, "task.txt")
    if os.path.exists(task_file):
        with open(task_file, encoding="utf-8") as handle:
            raw_task = handle.read().strip()
        if raw_task.isdigit():
            ts_extend_lock(fresh, name, int(raw_task), now_dt)
            submit_file = os.path.join(work, "submit.txt")
            att_file = os.path.join(work, "att.json")
            is_submit = os.path.exists(att_file) or (
                os.path.exists(submit_file)
                and open(submit_file, encoding="utf-8").read().strip() == "1")
            if is_submit:
                try:
                    qc_reopen_on_fix(fresh, _ts_task(fresh, int(raw_task)), now_dt)
                except TaskStepError:
                    pass

by_cid = {}
without_cid = []
for message in fresh["messages"] + mine.get("messages", []):
    cid = message.get("cid")
    if cid:
        by_cid.setdefault(cid, message)
    elif message not in without_cid:
        without_cid.append(message)
fresh["messages"] = sorted(
    without_cid + list(by_cid.values()),
    key=lambda item: int(item.get("id", 0)),
)
fresh["seq"] = max(
    [int(fresh.get("seq", 0)), int(mine.get("seq", 0))]
    + [int(item.get("id", 0)) for item in fresh["messages"]]
)

with open(os.path.join(work, "merged.json"), "w", encoding="utf-8") as handle:
    json.dump([{"key": os.environ.get("DOC_KEY", "museBridge"), "value": json.dumps(fresh)}], handle)
PYEOF
  if [ -f "$WORK/abort" ]; then
    cat "$WORK/abort" >&2
    echo >&2
    post_correction
    exit 1
  fi

  api_put < "$WORK/merged.json" >/dev/null
  api_get > "$WORK/verify.json"
  if NAME="$NAME" WORK="$WORK" python3 <<'PYEOF'
import json
import os
import sys

work = os.environ["WORK"]
name = os.environ["NAME"]
with open(os.path.join(work, "verify.json"), encoding="utf-8") as handle:
    rows = json.load(handle)
doc = json.loads(rows[0]["value"])
cid_file = os.path.join(work, "verify-cid.txt")
patch_file = os.path.join(work, "verify-patch.txt")
task_file = os.path.join(work, "verify-task.json")
if os.path.exists(task_file):
    # v4.10: pastikan mutasi langkah kita yang bertahan, bukan penulis lain.
    with open(task_file, encoding="utf-8") as handle:
        spec = json.load(handle)
    task = next((t for t in doc.get("tasks", []) if isinstance(t, dict)
                 and str(t.get("id")) == str(spec["tid"])), None)
    steps = task.get("steps") if task and isinstance(task.get("steps"), list) else []
    step = steps[spec["step"]] if 0 <= spec["step"] < len(steps) else {}
    lock = task.get("lock") if task and isinstance(task.get("lock"), dict) else None
    holder = (lock or {}).get("holder")
    if not holder:
        holder = next((s.get("agent") for s in steps if s.get("status") == "jalan"), None) or \
            next((s.get("agent") for s in steps if s.get("status") != "selesai"), None) or "-"
    with open(os.path.join(work, "holder.txt"), "w", encoding="utf-8") as handle:
        handle.write(str(holder))
    if spec.get("cid") and any(m.get("cid") == spec["cid"] for m in doc.get("messages", [])):
        with open(os.path.join(work, "cid-present.txt"), "w", encoding="utf-8") as handle:
            handle.write("1")
    if spec["action"] == "qc":
        # qc_verify inline (verify script has no core): check + group msg cid.
        checks = ((task or {}).get("qc") or {}).get("checks") or []
        ok = bool(spec.get("cid")) and any(
            isinstance(c, dict) and c.get("cid") == spec["cid"] and c.get("by") == name
            for c in checks) and any(
            m.get("cid") == spec["cid"] for m in doc.get("messages", []))
    else:
        ok = step.get("agent") == name
        if spec.get("cid"):
            ok = ok and any(m.get("cid") == spec["cid"] for m in doc.get("messages", []))
    if spec["action"] == "ambil":
        ok = ok and step.get("status") == "jalan" and \
            ((task or {}).get("mode") == "paralel" or (lock or {}).get("holder") == name)
    elif spec["action"] == "selesai":
        ok = ok and step.get("status") == "selesai"
    elif spec["action"] == "lepas":
        ok = ok and step.get("status") == "antre" and (lock or {}).get("holder") != name
    elif spec["action"] == "qc":
        pass  # ok already computed via qc_verify above
    else:
        ok = False
elif os.path.exists(cid_file):
    with open(cid_file, encoding="utf-8") as handle:
        cid = handle.read().strip()
    ok = any(message.get("cid") == cid for message in doc.get("messages", []))
else:
    with open(patch_file, encoding="utf-8") as handle:
        stamp = handle.read().strip()
    ok = any(
        member.get("name") == name and isinstance(member.get("status"), dict)
        and member["status"].get("lastCheck") == stamp
        for member in doc.get("members", [])
    )
sys.exit(0 if ok else 1)
PYEOF
  then
    if [ "$cmd" = "status" ]; then
      STATE="$STATE" python3 -c 'import json,os,time
try:
    st=json.load(open(os.environ["STATE"]))
except Exception:
    st={}
st["last_presence"]=time.time()
json.dump(st,open(os.environ["STATE"],"w"))'
    fi
    if [ "$QUIET" != "1" ]; then
      cat "$WORK/out.txt"
      echo
    fi
    exit 0
  fi

  attempt=$((attempt + 1))
  sleep "$attempt"
done

if [ -n "$TASK_ACTION" ]; then
  HOLDER="$(cat "$WORK/holder.txt" 2>/dev/null || echo "-")"
  echo "ERR: kalah race tugas #$TASK_NO, sekarang dipegang @$HOLDER / cek panel Tugas" >&2
  post_correction
else
  echo "ERR: tulisan tertimpa berkali-kali, coba lagi sebentar lagi" >&2
fi
exit 1
