#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Auto Setup Standalone VLESS + XHTTP + TLS (Xray Core 26.x) — KHONG CAN PANEL
# Giong y het cau hinh XHTTP + extra (xPaddingObfsMode, tokenish, X-Request-Id)
# Tu dong cap SSL, tao config.json, kiem thu thuc te, xuat link + QR PNG.
# ==============================================================================

DOMAIN=""
PATH_XHTTP="/vducdev"
CLIENT_ADDRESS="www.speedtest.net"
PORT="443"
UUID_VAL=""
REMARK="vducdec-sever-free-by-4ggiare.cloud"
CF_TOKEN=""
FORCE_MANUAL_DNS="0"
USE_EXTRA="1"
SKIP_E2E="0"

usage() {
  cat <<'EOF'
Cach dung:
  bash setup-vless-xhttp-standalone.sh --domain <DOMAIN> [tuy chon]

Tham so:
  --domain <DOMAIN>      Domain SNI/Host/SSL cua VPS (bat buoc, vd: vn16.4ggiare.cloud)
  --path <PATH>          XHTTP path (mac dinh: /vducdev)
  --client-addr <HOST>   Address client ket noi (mac dinh: www.speedtest.net)
  --port <PORT>          Cong lang nghe (mac dinh: 443)
  --uuid <UUID>          UUID v4 tuy chon (bo trong se tu sinh UUID v4 moi)
  --remark <NAME>        Ten hien thi (mac dinh: vducdec-sever-free-by-4ggiare.cloud)
  --cf-token <TOKEN>     Cloudflare API Token cap/gia han SSL DNS-01 tu dong (khuyen nghi)
  --manual-dns           Ep dung che do DNS-01 TXT thu cong
  --no-extra             Tat khoi extra Xray 26.x (dung XHTTP chuan tuong thich app cu 25.x)
  --skip-e2e             Bo qua bai test ket noi cuoi cung
  -h, --help             Hien thi huong dan

Vi du nhanh:
  bash setup-vless-xhttp-standalone.sh --domain vn16.4ggiare.cloud
  bash setup-vless-xhttp-standalone.sh --domain vn16.4ggiare.cloud --cf-token "YOUR_CF_TOKEN"
  bash setup-vless-xhttp-standalone.sh --domain vn16.4ggiare.cloud --path /vducdev --remark "VN16-FREE"
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --path) PATH_XHTTP="$2"; shift 2 ;;
    --client-addr) CLIENT_ADDRESS="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --uuid) UUID_VAL="$2"; shift 2 ;;
    --remark) REMARK="$2"; shift 2 ;;
    --cf-token) CF_TOKEN="$2"; shift 2 ;;
    --manual-dns) FORCE_MANUAL_DNS="1"; shift ;;
    --no-extra) USE_EXTRA="0"; shift ;;
    --skip-e2e) SKIP_E2E="1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "[ERROR] Tham so khong hop le: $1"; usage; exit 1 ;;
  esac
done

if [[ $EUID -ne 0 ]]; then
  echo "[ERROR] Hay chay script bang quyen root (sudo -i)."
  exit 1
fi

if [[ -z "$DOMAIN" ]]; then
  read -rp "Nhap Domain VPS cho SSL/SNI/Host (vd: vn16.4ggiare.cloud): " DOMAIN
fi
if [[ -z "$CF_TOKEN" && "$FORCE_MANUAL_DNS" == "0" ]]; then
  read -rp "Nhap Cloudflare API Token cho SSL DNS-01 tu dong (Enter de bo qua / dung TXT thu cong): " CF_TOKEN || true
fi

if [[ -z "$DOMAIN" ]]; then
  echo "[ERROR] Thieu --domain."
  exit 1
fi
[[ "$PATH_XHTTP" == /* ]] || PATH_XHTTP="/${PATH_XHTTP}"

CERT_DIR="/usr/local/etc/xray/certs"
CERT_FILE="${CERT_DIR}/fullchain.pem"
KEY_FILE="${CERT_DIR}/privkey.pem"

echo "========================================================================"
echo " CAI DAT STANDALONE VLESS + XHTTP + TLS (XRAY CORE 26.x - KHONG PANEL)"
echo " Domain  : ${DOMAIN} (SNI / Host / SSL)"
echo " Address : ${CLIENT_ADDRESS}:${PORT}"
echo " Path    : ${PATH_XHTTP} | Mode: auto | Extra OBFS: ${USE_EXTRA}"
echo " Remark  : ${REMARK}"
echo "========================================================================"

echo "[1/6] Kiem tra goi phu thuoc he thong..."
ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64) XRAY_ARCH="64" ;;
  aarch64|arm64) XRAY_ARCH="arm64-v8a" ;;
  *) echo "[ERROR] Khong ho tro kien truc CPU: $ARCH_RAW"; exit 1 ;;
esac

NEED_PKGS=()
for cmd_pkg in "curl:curl" "unzip:unzip" "python3:python3" "openssl:openssl" "dig:dnsutils" "socat:socat" "qrencode:qrencode"; do
  cmd="${cmd_pkg%%:*}"
  pkg="${cmd_pkg##*:}"
  command -v "$cmd" >/dev/null 2>&1 || NEED_PKGS+=("$pkg")
done
if [[ ${#NEED_PKGS[@]} -gt 0 ]]; then
  if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y -qq
    apt-get install -y -qq "${NEED_PKGS[@]}" cron
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y curl unzip python3 openssl bind-utils socat qrencode cronie
  elif command -v yum >/dev/null 2>&1; then
    yum install -y curl unzip python3 openssl bind-utils socat qrencode cronie
  fi
fi

PUBLIC_IP="$(curl -fsS --max-time 8 https://api.ipify.org || true)"
DNS_A="$(dig +short A "$DOMAIN" @1.1.1.1 | tr '\n' ' ' || true)"
echo "  - VPS Public IP  : ${PUBLIC_IP:-unknown}"
echo "  - DNS A ${DOMAIN} : ${DNS_A:-CHUA CO}"
if [[ -z "$DNS_A" ]]; then
  echo "[WARN] Domain ${DOMAIN} chua co ban ghi A tren DNS! Hay tao ban ghi A tro ve ${PUBLIC_IP} tren Cloudflare."
fi

echo "[2/6] Backup cau hinh cu (neu co)..."
TS="$(date -u +%Y%m%d-%H%M%SZ)"
BDIR="/root/backups/pre-standalone-xhttp-${TS}"
mkdir -p "$BDIR"
chmod 700 "$BDIR"
[[ -f /usr/local/etc/xray/config.json ]] && cp -a /usr/local/etc/xray/config.json "$BDIR/xray-config.json"
[[ -f /etc/systemd/system/xray.service ]] && cp -a /etc/systemd/system/xray.service "$BDIR/xray.service.bak"
[[ -f /root/vless-xhttp-info.txt ]] && cp -a /root/vless-xhttp-info.txt "$BDIR/"
[[ -f /root/vless-xhttp-qr.png ]] && cp -a /root/vless-xhttp-qr.png "$BDIR/"
(cd "$BDIR" && ls -A | grep -q . && sha256sum * > SHA256SUMS || true)
echo "  - Backup tai: ${BDIR}"

echo "[3/6] Cai dat / xac minh Xray Core 26.x chinh thuc..."
NEED_XRAY="1"
if [[ -x /usr/local/bin/xray ]]; then
  CUR_VER="$(/usr/local/bin/xray version 2>/dev/null | head -n1 || true)"
  if echo "$CUR_VER" | grep -qE 'Xray 26\.'; then
    echo "  - Da co san ${CUR_VER}"
    NEED_XRAY="0"
  fi
fi

if [[ "$NEED_XRAY" == "1" ]]; then
  TAG="$(curl -fsSL --max-time 15 https://api.github.com/repos/XTLS/Xray-core/releases/latest | python3 -c 'import sys,json; print(json.load(sys.stdin)["tag_name"])')"
  echo "  - Dang tai XTLS/Xray-core ${TAG} (Xray-linux-${XRAY_ARCH}.zip)..."
  mkdir -p /tmp/xray-dl /usr/local/share/xray
  curl -fsSL -o /tmp/xray-dl/xray.zip "https://github.com/XTLS/Xray-core/releases/download/${TAG}/Xray-linux-${XRAY_ARCH}.zip"
  unzip -o -q /tmp/xray-dl/xray.zip -d /tmp/xray-dl
  install -m 755 /tmp/xray-dl/xray /usr/local/bin/xray
  [[ -f /tmp/xray-dl/geoip.dat ]] && install -m 644 /tmp/xray-dl/geoip.dat /usr/local/share/xray/geoip.dat
  [[ -f /tmp/xray-dl/geosite.dat ]] && install -m 644 /tmp/xray-dl/geosite.dat /usr/local/share/xray/geosite.dat
  rm -rf /tmp/xray-dl
  /usr/local/bin/xray version | head -n1
fi

id -u xray >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin -M xray
mkdir -p /usr/local/etc/xray "${CERT_DIR}"
chown -R root:xray /usr/local/etc/xray
chmod 750 /usr/local/etc/xray "${CERT_DIR}"

if [[ -z "$UUID_VAL" ]]; then
  UUID_VAL="$(/usr/local/bin/xray uuid)"
fi
echo "  - UUID su dung: ${UUID_VAL}"

echo "[4/6] Kiem tra / cap chung chi SSL Let's Encrypt cho ${DOMAIN}..."
NEED_CERT="1"
if [[ -f "$CERT_FILE" && -f "$KEY_FILE" ]]; then
  if openssl x509 -in "$CERT_FILE" -noout -text 2>/dev/null | grep -q "DNS:${DOMAIN}" && \
     openssl x509 -in "$CERT_FILE" -checkend 2592000 -noout >/dev/null 2>&1; then
    echo "  - Chung chi SSL hop le cho ${DOMAIN} da ton tai, tai su dung."
    NEED_CERT="0"
  fi
fi

if [[ "$NEED_CERT" == "1" ]]; then
  if [[ ! -x /root/.acme.sh/acme.sh ]]; then
    curl -fsSL https://get.acme.sh | sh -s "email=ssl@${DOMAIN}"
  fi
  /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt

  PORT80_BUSY="0"
  if ss -tlnp 2>/dev/null | grep -qE '(:80\s|\*:80\s)'; then
    PORT80_BUSY="1"
  fi

  if [[ -n "$CF_TOKEN" ]]; then
    echo "  - Cap SSL tu dong qua Cloudflare DNS-01 (dns_cf)..."
    export CF_Token="$CF_TOKEN"
    /root/.acme.sh/acme.sh --issue --dns dns_cf -d "$DOMAIN" --keylength ec-256 --force
  elif [[ "$FORCE_MANUAL_DNS" == "1" || "$PORT80_BUSY" == "1" ]]; then
    echo "  - Cong 80 dang ban hoac chon DNS thu cong -> dung DNS-01 TXT..."
    set +e
    ACME_OUT="$(/root/.acme.sh/acme.sh --issue --dns -d "$DOMAIN" --keylength ec-256 --yes-I-know-dns-manual-mode-enough-go-ahead-please 2>&1)"
    set -e
    echo "$ACME_OUT"
    TXT_NAME="$(echo "$ACME_OUT" | grep -oE "_acme-challenge\.[A-Za-z0-9._-]+" | head -n1 || echo "_acme-challenge.${DOMAIN}")"
    TXT_VAL="$(echo "$ACME_OUT" | grep -A1 "TXT value:" | grep -oE "'[^']+'" | tr -d "'" | head -n1 || true)"
    echo "========================================================================"
    echo " HAY THEM BAN GHI TXT SAU LEN CLOUDFLARE DNS:"
    echo "   Type    : TXT"
    echo "   Name    : ${TXT_NAME}"
    echo "   Content : ${TXT_VAL}"
    echo "========================================================================"
    while true; do
      read -rp "Sau khi them xong ban ghi TXT tren Cloudflare, bam Enter de xac thuc: " _
      FOUND_TXT="$(dig +short TXT "$TXT_NAME" @1.1.1.1 | tr -d '"' || true)"
      echo "  - Ket qua dig @1.1.1.1: ${FOUND_TXT:-CHUA THAY}"
      if [[ -z "$TXT_VAL" ]] || echo "$FOUND_TXT" | grep -Fq "$TXT_VAL"; then
        break
      fi
      echo "  [WARN] Ban ghi TXT chua khop/chua cap nhat. Doi 10s roi bam Enter thu lai."
    done
    /root/.acme.sh/acme.sh --renew -d "$DOMAIN" --ecc --yes-I-know-dns-manual-mode-enough-go-ahead-please
  else
    echo "  - Cong 80 dang trong -> cap SSL bang HTTP-01 standalone..."
    if ! /root/.acme.sh/acme.sh --issue --standalone -d "$DOMAIN" --keylength ec-256; then
      echo "[ERROR] HTTP-01 that bai (co the domain dang bat may cam Cloudflare). Hay chay lai kem --cf-token hoac --manual-dns."
      exit 1
    fi
  fi

  /root/.acme.sh/acme.sh --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file "$CERT_FILE" \
    --key-file "$KEY_FILE" \
    --reloadcmd 'chown root:xray /usr/local/etc/xray/certs/fullchain.pem /usr/local/etc/xray/certs/privkey.pem && chmod 644 /usr/local/etc/xray/certs/fullchain.pem && chmod 640 /usr/local/etc/xray/certs/privkey.pem && (systemctl is-active --quiet xray && systemctl restart xray || true)'
fi

chown root:xray "$CERT_FILE" "$KEY_FILE"
chmod 644 "$CERT_FILE"
chmod 640 "$KEY_FILE"

echo "[5/6] Tao /usr/local/etc/xray/config.json va khoi dong xray.service..."
python3 - "$UUID_VAL" "$DOMAIN" "$PATH_XHTTP" "$PORT" "$CERT_FILE" "$KEY_FILE" "$USE_EXTRA" <<'PY'
import json, sys

uuid_val, domain, path_xhttp, port, cert_file, key_file, use_extra = sys.argv[1:]
xhttp_settings = {
    "host": domain,
    "path": path_xhttp,
    "mode": "auto",
}
if use_extra == "1":
    xhttp_settings["extra"] = {
        "seqPlacement": "path",
        "sessionIDPlacement": "path",
        "xPaddingBytes": "100-1000",
        "xPaddingHeader": "X-Request-Id",
        "xPaddingKey": "_cb",
        "xPaddingMethod": "tokenish",
        "xPaddingObfsMode": True,
        "xPaddingPlacement": "header",
    }

cfg = {
    "log": {"loglevel": "warning"},
    "inbounds": [
        {
            "tag": f"vless-xhttp-tls-{port}",
            "listen": "0.0.0.0",
            "port": int(port),
            "protocol": "vless",
            "settings": {
                "clients": [{"id": uuid_val}],
                "decryption": "none",
            },
            "streamSettings": {
                "network": "xhttp",
                "security": "tls",
                "tlsSettings": {
                    "serverName": domain,
                    "alpn": ["h2", "http/1.1"],
                    "minVersion": "1.2",
                    "certificates": [
                        {"certificateFile": cert_file, "keyFile": key_file}
                    ],
                },
                "xhttpSettings": xhttp_settings,
            },
            "sniffing": {"enabled": True, "destOverride": ["http", "tls"]},
        }
    ],
    "outbounds": [
        {"tag": "direct", "protocol": "freedom"},
        {"tag": "block", "protocol": "blackhole"},
    ],
    "routing": {
        "domainStrategy": "AsIs",
        "rules": [
            {"type": "field", "outboundTag": "block", "protocol": ["bittorrent"]},
            {
                "type": "field",
                "outboundTag": "block",
                "ip": [
                    "127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12",
                    "192.168.0.0/16", "169.254.0.0/16", "::1/128",
                    "fc00::/7", "fe80::/10",
                ],
            },
        ],
    },
}

staging = "/usr/local/etc/xray/.config.standalone.staging.json"
with open(staging, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
    f.write("\n")
PY

/usr/local/bin/xray run -test -config /usr/local/etc/xray/.config.standalone.staging.json
chown root:xray /usr/local/etc/xray/.config.standalone.staging.json
chmod 640 /usr/local/etc/xray/.config.standalone.staging.json
mv -f /usr/local/etc/xray/.config.standalone.staging.json /usr/local/etc/xray/config.json

cat > /etc/systemd/system/xray.service <<EOF
[Unit]
Description=Xray Core 26.x Standalone (VLESS + XHTTP + TLS on ${PORT})
Documentation=https://github.com/xtls
After=network.target nss-lookup.target
Wants=network.target

[Service]
User=xray
Group=xray
Type=simple
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadOnlyPaths=/usr/local/etc/xray
ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json
Restart=on-failure
RestartPreventExitStatus=23
RestartSec=5
LimitNPROC=512
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF

# Stop panel agents if present on this VPS (do NOT touch XrayR on :80 or sshd on :22)
for svc in v2board-xray-agent V2bX; do
  if systemctl is-active --quiet "$svc" 2>/dev/null; then
    systemctl stop "$svc"
    systemctl disable "$svc" || true
  fi
done

systemctl daemon-reload
systemctl enable xray
systemctl restart xray
sleep 2
systemctl is-active xray

echo "[6/6] Xuat link VLESS, QR Code va kiem thu ket noi thuc te..."
python3 - "$UUID_VAL" "$DOMAIN" "$PATH_XHTTP" "$PORT" "$CLIENT_ADDRESS" "$REMARK" "$USE_EXTRA" "$PUBLIC_IP" "$SKIP_E2E" <<'PY'
import json, os, subprocess, sys, tempfile, time
from datetime import datetime, timezone
from urllib.parse import quote

uuid_val, domain, path_xhttp, port, client_addr, remark, use_extra, pub_ip, skip_e2e = sys.argv[1:]
extra_obj = {
    "seqPlacement": "path",
    "sessionIDPlacement": "path",
    "xPaddingBytes": "100-1000",
    "xPaddingHeader": "X-Request-Id",
    "xPaddingKey": "_cb",
    "xPaddingMethod": "tokenish",
    "xPaddingObfsMode": True,
    "xPaddingPlacement": "header",
} if use_extra == "1" else None

uri = (
    f"vless://{uuid_val}@{client_addr}:{port}"
    f"?encryption=none"
    f"&security=tls"
    f"&sni={quote(domain, safe='')}"
    f"&alpn={quote('h2,http/1.1', safe='')}"
    f"&fp=chrome"
    f"&type=xhttp"
    f"&host={quote(domain, safe='')}"
    f"&path={quote(path_xhttp, safe='')}"
    f"&mode=auto"
)
if extra_obj is not None:
    extra_json = json.dumps(extra_obj, separators=(",", ":"))
    uri += f"&extra={quote(extra_json, safe='')}"
else:
    extra_json = "(none - XHTTP chuan)"
uri += f"#{quote(remark, safe='-_.')}"

qr_png = "/root/vless-xhttp-qr.png"
subprocess.run(["qrencode", "-t", "PNG", "-s", "8", "-m", "2", "-l", "M", "-o", qr_png, uri], check=True)
os.chmod(qr_png, 0o600)
qr_ascii = subprocess.check_output(["qrencode", "-t", "UTF8", "-l", "M", uri], text=True).rstrip("\n")

now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
info_txt = f"""================================================================================
THONG TIN KET NOI VLESS + XHTTP + TLS (STANDALONE) — {domain.upper()}
Tao luc: {now_utc}
================================================================================

1. VLESS URI HOAN CHINH (Import vao v2rayNG / v2rayN / Hiddify):
{uri}

--------------------------------------------------------------------------------
THONG SO CHI TIET
--------------------------------------------------------------------------------
2.  Remark         : {remark}
3.  UUID           : {uuid_val}
4.  Address        : {client_addr} (VPS IPv4: {pub_ip})
5.  Port           : {port}
6.  Protocol       : VLESS
7.  Encryption     : none
8.  Transport      : xhttp
9.  XHTTP Mode     : auto
10. XHTTP Path     : {path_xhttp}
11. XHTTP Host     : {domain}
12. Security       : tls (Allow Insecure: false)
13. SNI            : {domain}
14. ALPN           : h2,http/1.1
15. Fingerprint    : chrome
16. XHTTP Extra    : {extra_json}

--------------------------------------------------------------------------------
QR CODE (Anh PNG luu tai: {qr_png})
--------------------------------------------------------------------------------
{qr_ascii}
================================================================================
"""
info_path = "/root/vless-xhttp-info.txt"
with open(info_path, "w", encoding="utf-8") as f:
    f.write(info_txt)
os.chmod(info_path, 0o600)

if skip_e2e == "0":
    xhttp_cli = {"host": domain, "path": path_xhttp, "mode": "auto"}
    if extra_obj is not None:
        xhttp_cli["extra"] = extra_obj

    def run_e2e(label, addr, sock_port):
        cli = {
            "log": {"loglevel": "warning"},
            "inbounds": [{"listen": "127.0.0.1", "port": sock_port, "protocol": "socks"}],
            "outbounds": [{
                "protocol": "vless",
                "settings": {"address": addr, "port": int(port), "id": uuid_val, "encryption": "none"},
                "streamSettings": {
                    "network": "xhttp",
                    "security": "tls",
                    "tlsSettings": {"serverName": domain, "alpn": ["h2", "http/1.1"], "fingerprint": "chrome"},
                    "xhttpSettings": xhttp_cli,
                },
            }],
        }
        f = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False)
        json.dump(cli, f); f.close()
        p = subprocess.Popen(["/usr/local/bin/xray", "run", "-config", f.name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        time.sleep(0.8)
        r = subprocess.run(["curl", "-sS", "--max-time", "10", "--socks5-hostname", f"127.0.0.1:{sock_port}", "https://api.ipify.org"], capture_output=True, text=True)
        p.terminate(); p.communicate(timeout=3); os.unlink(f.name)
        ok = (r.returncode == 0 and (not pub_ip or r.stdout.strip() == pub_ip))
        print(f"  - [{'PASS' if ok else 'FAIL'}] {label}: exit={r.returncode} ip={r.stdout.strip()!r} err={r.stderr.strip()!r}")
        return ok

    ok1 = run_e2e(f"Qua {client_addr}:{port} (Cloudflare)", client_addr, 19701)
    ok2 = run_e2e(f"Truc tiep {domain}:{port}", domain, 19702)
    if not (ok1 and ok2):
        print("[WARN] Mot trong cac bai test ket noi that bai! Kiem tra lai DNS Cloudflare / SSL.")
        sys.exit(1)

print("")
print("========================================================================")
print(" LINK VLESS HOAN CHINH:")
print(uri)
print("========================================================================")
print(f" File config : /usr/local/etc/xray/config.json")
print(f" File info   : {info_path}")
print(f" File QR PNG : {qr_png}")
print("========================================================================")
PY
