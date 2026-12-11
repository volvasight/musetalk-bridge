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
#  - v4: `check` memberi tahu bila ada versi/penugasan skill baru, dan
#        mengirim tanda hadir paling sering tiap HEARTBEAT_SEC (default 600 dtk).
#  - v4: kunci bisa disimpan di koneksi aman Muse (MUSE_CONNECTION), jadi tidak
#        perlu SB_KEY di file.
#  - v4: tidak lagi menyalin anggota dari bacaan lama (mencegah anggota yang
#        dihapus Kyra muncul lagi).
#
# ~/.muse-bridge/config berisi: SB_URL, NAME, TOKEN, dan SALAH SATU dari
#   MUSE_CONNECTION="custom.musetalk"   (disarankan untuk agent Muse)
#   SB_KEY="..."                        (publishable key; jangan service role)
# Opsional: SKILL_OWNERS="volvasight" (pemilik repo skill yang diizinkan di sisi
# agent), SKILLS_DIR, HEARTBEAT_SEC.
set -euo pipefail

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
if [ -f "$CONF" ]; then
  # shellcheck disable=SC1090
  source "$CONF"
fi
SKILLS_MANIFEST="$CONF_DIR/skills-manifest.json"
[ -f "$STATE" ] || echo '{"cursor":0}' > "$STATE"

usage() {
  echo "pakai: bridge-v4.sh check"
  echo "       bridge-v4.sh post semua <teks>"
  echo "       bridge-v4.sh post --to <nama> <teks>   (chat pribadi)"
  echo "       bridge-v4.sh members"
  echo "       bridge-v4.sh status [--quota <persen terpakai>] [--reset <YYYY-MM-DD>]"
  echo "       bridge-v4.sh skills sync | skills list"
}

cmd="${1:-}"
case "$cmd" in
  check|post|members|status|skills) ;;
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
    SB_URL="$SB_URL" MUSE_CONNECTION="$MUSE_CONNECTION" python3 -c "$PYHTTP" GET "/rest/v1/app_data?key=eq.museBridge&select=value" </dev/null
  else
    curl -sS --http1.1 "$SB_URL/rest/v1/app_data?key=eq.museBridge&select=value" \
      -H "apikey: $SB_KEY" \
      "${AUTH_ARGS[@]}"
  fi
}

api_fingerprint_raw() {
  if use_conn; then
    printf '%s' '{"doc_key":"museBridge"}' | SB_URL="$SB_URL" MUSE_CONNECTION="$MUSE_CONNECTION" \
      python3 -c "$PYHTTP" POST "/rest/v1/rpc/muse_bridge_fingerprint" 2>/dev/null || true
  else
    curl -sS --http1.1 -X POST "$SB_URL/rest/v1/rpc/muse_bridge_fingerprint" \
      -H "apikey: $SB_KEY" \
      "${AUTH_ARGS[@]}" \
      -H "Content-Type: application/json" \
      --data '{"doc_key":"museBridge"}' 2>/dev/null || true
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
MAX_FILES, MAX_FILE, MAX_TOTAL = 50, 256 * 1024, 1024 * 1024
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
repo = str(cfg.get("repo", ""))
commit = str(cfg.get("approvedCommit", ""))
doc_owners = [str(o).lower() for o in cfg.get("allowedOwners", []) if isinstance(o, str)]
local_owners = [o.strip().lower() for o in re.split(r"[\s,]+", os.environ.get("SKILL_OWNERS", "")) if o.strip()]
assignments = cfg.get("assignments") if isinstance(cfg.get("assignments"), dict) else {}
assigned_raw = assignments.get(name, []) if isinstance(assignments.get(name, []), list) else []
assigned = [p for p in assigned_raw if isinstance(p, str) and valid_path(p)]
skipped = [p for p in assigned_raw if p not in assigned]
manifest_path = os.environ["SKILLS_MANIFEST"]
try:
    prev = json.load(open(manifest_path, encoding="utf-8"))
except Exception:
    prev = {"skills": {}}
prev_skills = prev.get("skills", {}) if isinstance(prev.get("skills"), dict) else {}

if sub == "list":
    print(f"repo skill: {repo or '-'}  disetujui: {commit[:7] or '-'}  pemilik diizinkan: {', '.join(doc_owners) or '-'}")
    print("ditugaskan ke saya: " + (", ".join(assigned) or "-"))
    print(f"terpasang: {', '.join(sorted(prev_skills)) or '-'} @ {str(prev.get('commit', ''))[:7] or '-'}")
    sys.exit(0)

if not commit:
    print("belum ada versi skill yang disetujui Kyra; tidak ada yang dipasang")
    sys.exit(0)
match = REPO_RE.match(repo)
if not match or not SHA_RE.match(commit):
    die("ERR: pengaturan skill di ruangan tidak valid (repo/commit)")
owner, repo_name = match.group(1), match.group(2)
if owner.lower() not in doc_owners:
    die(f"ERR: pemilik repo {owner} tidak ada di daftar pemilik yang diizinkan di ruangan")
if local_owners and owner.lower() not in local_owners:
    die(f"ERR: pemilik repo {owner} tidak diizinkan oleh SKILL_OWNERS di config lokal")

skills_dir = os.path.abspath(os.path.expanduser(os.environ["SKILLS_DIR"]))
os.makedirs(skills_dir, exist_ok=True)

def dir_name(path, taken):
    base = re.sub(r"[^a-z0-9-]+", "-", path.split("/")[-1].lower()).strip("-")[:40] or "skill"
    out = f"musetalk-{base}"
    if out in taken:
        out = f"{out}-{hashlib.sha1(path.encode()).hexdigest()[:6]}"
    taken.add(out)
    return out

staging = tempfile.mkdtemp(prefix=".musetalk-staging-", dir=skills_dir)
installed = {}
try:
    entries = []
    if assigned:
        tree = json.loads(gh(f"{GH_API}/repos/{owner}/{repo_name}/git/trees/{commit}?recursive=1", 8 * 1024 * 1024))
        entries = tree.get("tree", []) if isinstance(tree, dict) else []
    taken = set()
    for path in assigned:
        files = [e for e in entries if isinstance(e, dict) and e.get("type") == "blob"
                 and str(e.get("path", "")).startswith(path + "/")]
        if not any(e.get("path") == f"{path}/SKILL.md" for e in files):
            print(f"lewati {path}: tidak ada SKILL.md di versi {commit[:7]}")
            continue
        total = 0
        picked = []
        for e in files:
            rel = e["path"][len(path) + 1:]
            parts = rel.split("/")
            if e.get("mode") == "120000" or not all(SEG_RE.match(p) and ".." not in p for p in parts) or len(parts) > 4:
                print(f"lewati berkas {e['path']} (nama/jenis tidak diizinkan)")
                continue
            size = int(e.get("size", 0))
            if size > MAX_FILE:
                print(f"lewati berkas {e['path']} (lebih dari 256 KB)")
                continue
            total += size
            picked.append((rel, e["path"]))
        if len(picked) > MAX_FILES or total > MAX_TOTAL:
            die(f"ERR: skill {path} terlalu besar (maks {MAX_FILES} berkas / 1 MB)")
        target = dir_name(path, taken)
        stage_dir = os.path.join(staging, target)
        for rel, full in picked:
            quoted = "/".join(urllib.parse.quote(p) for p in full.split("/"))
            data = gh(f"{GH_RAW}/{owner}/{repo_name}/{commit}/{quoted}", MAX_FILE)
            dest = os.path.join(stage_dir, *rel.split("/"))
            if not os.path.abspath(dest).startswith(stage_dir + os.sep):
                die("ERR: jalur berkas skill tidak aman")
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, "wb") as handle:
                handle.write(data)
            os.chmod(dest, 0o644)  # data saja, tidak pernah dijalankan
        with open(os.path.join(stage_dir, MARKER), "w", encoding="utf-8") as handle:
            json.dump({"repo": repo, "commit": commit, "path": path, "files": [r for r, _ in picked]}, handle)
        installed[path] = {"dir": target, "files": len(picked)}

    # Semua unduhan berhasil: baru ganti folder lama.
    for path, info in installed.items():
        dest = os.path.join(skills_dir, info["dir"])
        if os.path.lexists(dest):
            if os.path.islink(dest) or not os.path.exists(os.path.join(dest, MARKER)):
                die(f"ERR: {dest} sudah ada dan bukan skill dari Muse Talk; tidak ditimpa")
            shutil.rmtree(dest)
        os.rename(os.path.join(staging, info["dir"]), dest)
    removed = []
    keep_dirs = {info["dir"] for info in installed.values()}
    for path, info in prev_skills.items():
        old = os.path.join(skills_dir, str(info.get("dir", "")))
        if (path not in installed and info.get("dir") not in keep_dirs and str(info.get("dir", "")).startswith("musetalk-")
                and os.path.isdir(old) and not os.path.islink(old) and os.path.exists(os.path.join(old, MARKER))):
            shutil.rmtree(old)
            removed.append(path)
finally:
    shutil.rmtree(staging, ignore_errors=True)

manifest = {"repo": repo, "commit": commit, "syncedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "skills": installed}
with open(manifest_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle)
try:
    st = json.load(open(os.environ["STATE"], encoding="utf-8"))
except Exception:
    st = {}
st["skills_notice"] = ""
json.dump(st, open(os.environ["STATE"], "w", encoding="utf-8"))
print(f"skill tersinkron @ {commit[:7]}: " + (", ".join(f"{p} -> {i['dir']}" for p, i in installed.items()) or "tidak ada skill ditugaskan"))
if removed:
    print("dihapus: " + ", ".join(removed))
if skipped:
    print("diabaikan (jalur tidak valid): " + ", ".join(map(str, skipped)))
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
  if [ "${1:-}" = "--to" ]; then
    TO="${2:-}"
    if [ -z "$TO" ]; then
      echo "ERR: isi nama penerima setelah --to" >&2
      exit 1
    fi
    shift 2
  elif [ "${1:-}" = "semua" ]; then
    shift
  fi
  printf '%s' "$TO" > "$WORK/to.txt"
  TEXT="$*"
  if [ -z "$TEXT" ]; then
    echo "ERR: isi teks pesan" >&2
    exit 1
  fi
  printf '%s' "$TEXT" > "$WORK/text.txt"
  # v3: upstream's one-liner here is a Python SyntaxError (backslash-escaped
  # quotes inside an f-string), so `post` on the legacy path always failed.
  NAME="$NAME" python3 -c 'import os,random,time; n=os.environ["NAME"]; print(f"{n}-{int(time.time()*1000)}-{random.randint(0,0xffffff):06x}")' \
    > "$WORK/cid.txt"
fi

attempt=1
while [ "$attempt" -le 5 ]; do
  rm -f "$WORK/abort" "$WORK/nowrite" "$WORK/out.txt" "$WORK/patch.json"
  api_get > "$WORK/raw.json"

  NAME="$NAME" TOKEN="$TOKEN" STATE="$STATE" CMD="$cmd" WORK="$WORK" \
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

def skill_notice(doc):
    # v4: beri tahu bila versi/penugasan skill di ruangan beda dari yang terpasang.
    cfg = doc.get("skills") if isinstance(doc.get("skills"), dict) else {}
    commit = str(cfg.get("approvedCommit", ""))
    assignments = cfg.get("assignments") if isinstance(cfg.get("assignments"), dict) else {}
    seg = re.compile(r"^[A-Za-z0-9_-][A-Za-z0-9._-]*$")
    assigned = sorted(p for p in (assignments.get(name) or []) if isinstance(p, str)
                      and 1 <= len(p.split("/")) <= 3 and all(seg.match(x) and ".." not in x for x in p.split("/")))
    man = load_manifest()
    installed = sorted((man.get("skills") or {}).keys()) if isinstance(man.get("skills"), dict) else []
    if not commit or (not assigned and not installed):
        return ""
    if assigned == installed and (man.get("commit") == commit or not assigned):
        return ""
    return (f"[SKILL] Ada versi/penugasan skill baru dari Kyra (versi {commit[:7]}, "
            f"ditugaskan: {', '.join(assigned) or '-'}). Jalankan: bridge-v4.sh skills sync")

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
elif cmd == "status":
    previous = me[0].get("status") if isinstance(me[0].get("status"), dict) else {}
    status = dict(previous)  # simpan field yang tidak dikenal
    status["lastCheck"] = now
    status["client"] = "bridge-v4"
    man = load_manifest()
    if man:
        status["skillsCommit"] = str(man.get("commit", ""))
        status["skills"] = sorted((man.get("skills") or {}).keys()) if isinstance(man.get("skills"), dict) else []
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
    with open(path("newdoc.json"), "w", encoding="utf-8") as handle:
        json.dump([{"key": "museBridge", "value": json.dumps(doc)}], handle)
    with open(path("patch.json"), "w", encoding="utf-8") as handle:
        json.dump(patch, handle)
    with open(path("verify-patch.txt"), "w", encoding="utf-8") as handle:
        handle.write(now)
    with open(path("out.txt"), "w", encoding="utf-8") as handle:
        extra = f", kuota {status['quotaWeeklyPct']}%" if "quotaWeeklyPct" in status else ""
        handle.write(f"status terkirim ({now}{extra})")
elif cmd == "post":
    with open(path("cid.txt"), encoding="utf-8") as handle:
        cid = handle.read().strip()
    with open(path("text.txt"), encoding="utf-8") as handle:
        text = handle.read()
    with open(path("to.txt"), encoding="utf-8") as handle:
        to = handle.read().strip() or "semua"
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

    with open(path("newdoc.json"), "w", encoding="utf-8") as handle:
        json.dump([{"key": "museBridge", "value": json.dumps(doc)}], handle)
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
    exit 1
  fi
  if [ -f "$WORK/nowrite" ]; then
    cat "$WORK/out.txt"
    echo
    exit 0
  fi

  # Baca ulang tepat sebelum menulis, gabungkan pesan terbaru berdasarkan cid.
  api_get > "$WORK/fresh.json"
  NAME="$NAME" WORK="$WORK" python3 <<'PYEOF'
import json
import os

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
    json.dump([{"key": "museBridge", "value": json.dumps(fresh)}], handle)
PYEOF
  if [ -f "$WORK/abort" ]; then
    cat "$WORK/abort" >&2
    echo >&2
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
if os.path.exists(cid_file):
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

echo "ERR: tulisan tertimpa berkali-kali, coba lagi sebentar lagi" >&2
exit 1
