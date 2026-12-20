import importlib.util
import io
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
INSTALL_SH = ROOT / "scripts" / "install.sh"
VPNGATE_PY = ROOT / "scripts" / "vpngate_top20.py"
BASH = os.environ.get("BASH_UNDER_TEST") or (shutil.which("bash") if os.name != "nt" else None)
JQ = shutil.which("jq")


def load_vpngate_module(data_dir: Path):
    os.environ["EGRESS_POOL_DATA_DIR"] = str(data_dir)
    spec = importlib.util.spec_from_file_location("vpngate_top20_under_test", VPNGATE_PY)
    module = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(module)
    return module


def run_install_sh_snippet(snippet: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    assert BASH is not None
    script = (
        f'source <(sed \'$d\' "{INSTALL_SH.as_posix()}")\n'
        f"{snippet}\n"
    )
    run_env = {**os.environ, **(env or {})}
    return subprocess.run(
        [BASH, "-Eeuo", "pipefail", "-c", script],
        capture_output=True,
        text=True,
        env=run_env,
        timeout=20,
    )


def extract_embedded_python_after(marker: str) -> str:
    text = INSTALL_SH.read_text(encoding="utf-8")
    idx = text.find(marker)
    if idx < 0:
        raise AssertionError(f"marker not found in install.sh: {marker}")
    match = re.search(r"<<'PY'\n(.*?)\nPY\n", text[idx:], flags=re.S)
    if not match:
        raise AssertionError(f"embedded python block not found after {marker}")
    return match.group(1)


class VpngateSecurityTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.mod = load_vpngate_module(self.tmp / "egress")

    def test_ovpn_sanitizer_rejects_long_inline_block_injection(self):
        long_payload = "A" * 260 + " script-security 2"
        malicious = (
            "client\n"
            "dev tun\n"
            "proto tcp\n"
            "remote 1.1.1.1 443\n"
            "<ca>\n"
            "-----BEGIN CERTIFICATE-----\n"
            f"{long_payload}\n"
            "-----END CERTIFICATE-----\n"
            "</ca>\n"
        )
        with self.assertRaises(ValueError):
            self.mod.sanitize_ovpn_config(malicious, expected_host="1.1.1.1", expected_port=443, expected_proto="tcp")

    def test_ovpn_sanitizer_accepts_valid_config_with_comments_and_fallback(self):
        valid = (
            "client ; inline comment\n"
            "dev tun\n"
            "proto udp\n"
            "remote 1.1.1.1 1194\n"
            "cipher AES-128-CBC\n"
            "data-ciphers-fallback AES-128-CBC\n"
            "explicit-exit-notify 2\n"
            "<ca>\n"
            "-----BEGIN CERTIFICATE-----\n"
            "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA\n"
            "-----END CERTIFICATE-----\n"
            "</ca>\n"
        )
        rebuilt = self.mod.sanitize_ovpn_config(valid, expected_host="1.1.1.1", expected_port=1194, expected_proto="udp")
        self.assertIn("proto udp", rebuilt)
        self.assertIn("remote 1.1.1.1 1194", rebuilt)
        self.assertIn("data-ciphers-fallback AES-128-CBC", rebuilt)
        self.assertIn("explicit-exit-notify 2", rebuilt)

    def test_openvpn_base_command_hardening(self):
        cmd = self.mod.openvpn_base_command("/etc/egress/n1.ovpn", "vgtun0")
        self.assertNotIn("--capath", cmd)
        self.assertIn("--allow-compression", cmd)
        self.assertIn("no", cmd)
        self.assertIn("--script-security", cmd)
        self.assertIn("0", cmd)
        self.assertIn("--route-nopull", cmd)
        self.assertIn("dhcp-option", cmd)
        self.assertIn("ifconfig ", cmd)

    def test_route_tables_reject_reserved_linux_tables(self):
        cfg_dir = self.mod.CONFIG_DIR
        cfg_dir.mkdir(parents=True, exist_ok=True)
        valid_ovpn = self.mod.sanitize_ovpn_config(
            "client\ndev tun\nproto tcp\nremote 1.1.1.1 443\n"
            "<ca>\n-----BEGIN CERTIFICATE-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA\n-----END CERTIFICATE-----\n</ca>\n",
            expected_host="1.1.1.1",
            expected_port=443,
            expected_proto="tcp",
        )
        ovpn_path = cfg_dir / "node1.ovpn"
        ovpn_path.write_text(valid_ovpn, encoding="utf-8")

        base_node = {
            "name": "JP-1",
            "tag": "egress-1",
            "front_user": "u1",
            "dev": "vgtun0",
            "listen_host": "127.0.0.1",
            "listen_port": 33301,
            "remote_host": "1.1.1.1",
            "remote_port": 443,
            "proto": "tcp",
            "config_file": str(ovpn_path),
        }
        for reserved in (253, 254, 255):
            with self.assertRaises(ValueError):
                self.mod.validate_runtime_node({**base_node, "table": reserved})

        ok = self.mod.validate_runtime_node({**base_node, "table": self.mod.RUNTIME_TABLE_BASE})
        self.assertEqual(ok["table"], self.mod.RUNTIME_TABLE_BASE)

    def test_socks_check_credentials_fail_closed(self):
        self.assertFalse(self.mod.check_credentials("any", "any"))
        self.assertFalse(self.mod.check_credentials("", ""))

        self.mod.DATA_DIR.mkdir(parents=True, exist_ok=True)
        self.mod.STATE_FILE.write_text(json.dumps({"config": {}}), encoding="utf-8")
        self.assertFalse(self.mod.check_credentials("any", "any"))

        self.mod.STATE_FILE.write_text(
            json.dumps({"config": {"proxy_user": "alice", "proxy_pass": "secret123"}}),
            encoding="utf-8",
        )
        # Invalidate cache timestamp safety by setting fresh mtime
        self.mod._cred_cache = None
        self.assertTrue(self.mod.check_credentials("alice", "secret123"))
        self.assertFalse(self.mod.check_credentials("alice", "wrong"))
        self.assertFalse(self.mod.check_credentials("", ""))

    def test_remote_host_validation_blocks_ssrf_and_obfuscated_ips(self):
        for bad in (
            "127.0.0.1",
            "10.0.0.1",
            "100.64.0.1",
            "169.254.169.254",
            "192.168.1.1",
            "224.0.0.1",
            "0177.0.0.1",
            "2130706433",
            "localhost",
            "bad host",
        ):
            with self.assertRaises(ValueError, msg=f"should reject {bad}"):
                self.mod.validate_remote_host(bad)

        self.assertEqual(self.mod.validate_remote_host("1.1.1.1"), "1.1.1.1")
        self.assertEqual(self.mod.validate_remote_host("vpn.example.com"), "vpn.example.com")

    def test_format_uri_host_and_yaml_quote(self):
        self.assertEqual(self.mod.format_uri_host("2001:db8::1"), "[2001:db8::1]")
        self.assertEqual(self.mod.format_uri_host("[2001:db8::1]"), "[2001:db8::1]")
        self.assertEqual(self.mod.format_uri_host("1.1.1.1"), "1.1.1.1")
        self.assertEqual(self.mod.format_uri_host("example.com"), "example.com")

        quoted = self.mod.yaml_quote("a\u2028b\u2029c\u0085d")
        self.assertNotIn("\u2028", quoted)
        self.assertNotIn("\u2029", quoted)
        self.assertNotIn("\u0085", quoted)

    def test_ss2022_chacha20_multi_user_rejected_in_egress_pool(self):
        state = {
            "config": {"front_protocol": "ss2022"},
            "nodes": [
                {
                    "name": "JP-1",
                    "tag": "egress-1",
                    "front_user": "u1",
                    "front_uuid": "11111111-2222-3333-4444-555555555555",
                    "front_password": "pw1",
                    "listen_host": "127.0.0.1",
                    "listen_port": 33301,
                    "probe_status": "verified",
                    "dev": "vgtun0",
                    "table": 1000,
                }
            ],
        }
        self.mod.DATA_DIR.mkdir(parents=True, exist_ok=True)
        self.mod.STATE_FILE.write_text(json.dumps(state), encoding="utf-8")
        env = {**os.environ, "EGRESS_POOL_DATA_DIR": str(self.mod.DATA_DIR)}
        res = subprocess.run(
            [sys.executable, str(VPNGATE_PY), "emit-singbox-users", "--ss2022-cipher", "2022-blake3-chacha20-poly1305"],
            env=env,
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("multi-user Shadowsocks-2022", res.stderr)

    def test_read_only_cli_does_not_mutate_filesystem(self):
        nonexistent = self.tmp / "never-created"
        env = {**os.environ, "EGRESS_POOL_DATA_DIR": str(nonexistent)}
        out = subprocess.check_output([sys.executable, str(VPNGATE_PY), "names"], env=env, text=True, timeout=10)
        self.assertEqual(out.strip(), "")
        self.assertFalse(nonexistent.exists())


class InstallShSecurityAndProtocolTests(unittest.TestCase):
    def test_pptp_and_alpine_nat_removed_and_l2tp_policy_present(self):
        text = INSTALL_SH.read_text(encoding="utf-8")
        self.assertNotIn("install_pptpd_from_verified_source()", text)
        self.assertNotIn("alpine_nat_installer", text)
        self.assertNotIn("OPTIONAL_ACCESS_DEFAULT_PASSWORD", text)
        self.assertIn("--pol ipsec -j ACCEPT", text)
        self.assertIn("--pol none -j DROP", text)
        self.assertIn("TCPMSS --clamp-mss-to-pmtu", text)
        self.assertIn("refuse-pap", text)
        self.assertIn("refuse-chap", text)
        self.assertIn("refuse-mschap", text)
        self.assertIn("SING_BOX_VERSION=\"${SING_BOX_VERSION:-latest}\"", text)
        self.assertIn("ACME_SH_VERSION=\"${ACME_SH_VERSION:-3.1.8}\"", text)
        self.assertIn("CLOUDFLARED_VERSION=\"${CLOUDFLARED_VERSION:-2026.12.2}\"", text)

    def test_subscription_server_async_tls_and_live_http_behavior(self):
        code = extract_embedded_python_after("write_subscription_server_script()")
        # Structural TLS security invariants: no main-thread socket wrap, TLSv1.2+, hmac.compare_digest
        self.assertNotIn("httpd.socket = context.wrap_socket", code)
        self.assertIn("ssl_context.wrap_socket", code)
        self.assertIn("TLSVersion.TLSv1_2", code)
        self.assertIn("hmac.compare_digest", code)
        self.assertIn("--path-file", code)
        self.assertNotIn("--refresh-script", code)

        ns: dict[str, object] = {}
        exec(compile(code, "subscription_server.py", "exec"), ns)

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "clash-compatible.yaml").write_text("proxies:\n  - name: vless\n", encoding="utf-8")
            (root / "clash.yaml").write_text("proxies:\n  - name: anytls\n", encoding="utf-8")
            (root / "raw.txt").write_text("vless://demo\n", encoding="utf-8")

            handler_cls = ns["SubscriptionHandler"]
            handler_cls.root = root
            handler_cls.sub_path = "secret-token-123"
            server = ns["LimitedThreadingHTTPServer"](("127.0.0.1", 0), handler_cls, ssl_context=None)
            port = server.server_address[1]
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                # Wrong token -> 404 with security headers and minimal body
                with self.assertRaises(urllib.error.HTTPError) as ctx:
                    urllib.request.urlopen(f"http://127.0.0.1:{port}/wrong", timeout=5)
                self.assertEqual(ctx.exception.code, 404)
                self.assertEqual(ctx.exception.headers.get("X-Content-Type-Options"), "nosniff")
                self.assertEqual(ctx.exception.headers.get("Referrer-Policy"), "no-referrer")

                # Clash/Stash UA -> clash-compatible.yaml (no anytls)
                req = urllib.request.Request(
                    f"http://127.0.0.1:{port}/secret-token-123",
                    headers={"User-Agent": "Stash/2.5"},
                )
                with urllib.request.urlopen(req, timeout=5) as resp:
                    self.assertEqual(resp.status, 200)
                    self.assertEqual(resp.headers.get("X-Content-Type-Options"), "nosniff")
                    self.assertEqual(resp.headers.get("Cache-Control"), "no-store")
                    self.assertIn("vless", resp.read().decode("utf-8"))

                # Mihomo UA -> clash.yaml (full including anytls)
                req2 = urllib.request.Request(
                    f"http://127.0.0.1:{port}/secret-token-123",
                    headers={"User-Agent": "mihomo/1.19"},
                )
                with urllib.request.urlopen(req2, timeout=5) as resp2:
                    self.assertIn("anytls", resp2.read().decode("utf-8"))

                # HEAD request works
                head_req = urllib.request.Request(
                    f"http://127.0.0.1:{port}/secret-token-123?target=raw",
                    method="HEAD",
                )
                with urllib.request.urlopen(head_req, timeout=5) as resp3:
                    self.assertEqual(resp3.status, 200)
                    self.assertEqual(resp3.read(), b"")
            finally:
                server.shutdown()
                server.server_close()

    def test_certbot_nginx_migration_preserves_managed_comments(self):
        code = extract_embedded_python_after("migrate_existing_nginx_to_target_port()")
        with tempfile.TemporaryDirectory() as td:
            conf = Path(td) / "site.conf"
            conf.write_text(
                "server {\n"
                "    listen 443 ssl http2; # managed by Certbot\n"
                "    listen [::]:443 ssl ipv6only=on; # managed by Certbot\n"
                "    server_name example.com;\n"
                "}\n",
                encoding="utf-8",
            )
            script_path = Path(td) / "migrate.py"
            script_path.write_text(code, encoding="utf-8")
            mig_env = {**os.environ, "TARGET_PORT_ENV": "8443", "APP_NAME_ENV": "vless-xhttp-reality-self"}
            subprocess.check_call([sys.executable, str(script_path), str(conf)], env=mig_env, timeout=10)
            migrated = conf.read_text(encoding="utf-8")
            self.assertIn("listen 127.0.0.1:8443 ssl http2; # managed by Certbot", migrated)
            self.assertIn("# migrated by vless-xhttp-reality-self: listen [::]:443 ssl ipv6only=on; # managed by Certbot", migrated)

    @unittest.skipUnless(BASH, "set BASH_UNDER_TEST to Git Bash on Windows")
    def test_safe_load_kv_file_blocks_command_injection(self):
        with tempfile.TemporaryDirectory() as td:
            td_path = Path(td)
            pwned = td_path / "pwned"
            env_file = td_path / "install.env"
            env_file.write_text(
                f"DOMAIN='$(touch {pwned.as_posix()})'\n"
                "EVIL_KEY='should-be-ignored'\n"
                "EMAIL=admin@example.com\n"
                "HY2_PORT=34567\n",
                encoding="utf-8",
            )
            res = run_install_sh_snippet(
                f'EVIL_KEY="clean"\n'
                f'safe_load_kv_file "{env_file.as_posix()}" "DOMAIN EMAIL HY2_PORT"\n'
                f'printf "DOMAIN=%s|EMAIL=%s|HY2_PORT=%s|EVIL=%s\\n" "$DOMAIN" "$EMAIL" "$HY2_PORT" "$EVIL_KEY"'
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertFalse(pwned.exists(), "command substitution must never execute!")
            self.assertIn("EMAIL=admin@example.com", res.stdout)
            self.assertIn("HY2_PORT=34567", res.stdout)
            self.assertIn("EVIL=clean", res.stdout)

    @unittest.skipUnless(BASH, "set BASH_UNDER_TEST to Git Bash on Windows")
    def test_format_uri_host_is_global_ipv4_and_argo_helpers(self):
        snippet = """
        [[ "$(format_uri_host '2001:db8::1')" == '[2001:db8::1]' ]]
        [[ "$(format_uri_host '[2001:db8::1]')" == '[2001:db8::1]' ]]
        [[ "$(format_uri_host '1.1.1.1')" == '1.1.1.1' ]]
        [[ "$(format_uri_host 'example.com')" == 'example.com' ]]
        is_global_ipv4 '1.1.1.1'
        ! is_global_ipv4 '198.18.0.1'
        ! is_global_ipv4 '169.254.169.254'
        ! is_global_ipv4 '100.64.0.1'
        ! is_global_ipv4 '127.0.0.1'
        tok="$(argo_sanitize_token_input '  sudo cloudflared service install eyJhIjoiYiIsInQiOiJjIiwicyI6ImQifQ==  ')"
        [[ "$tok" == 'eyJhIjoiYiIsInQiOiJjIiwicyI6ImQifQ==' ]]
        argo_is_valid_token "$tok"
        ! argo_is_valid_token 'short'
        ! argo_is_valid_token 'has space inside token 123456789012345678901234567890'
        argo_is_valid_edge_server 'www.cloudflare.com'
        argo_is_valid_edge_server '1.1.1.1'
        argo_is_valid_edge_server '2606:4700:4700::1111'
        ! argo_is_valid_edge_server '999.1.1.1'
        SS2022_CIPHER='2022-blake3-chacha20-poly1305'
        SS2022_PASSWORD='server-key-only'
        SS2022_ORIGIN_PASSWORD='should-not-be-used'
        [[ "$(ss2022_client_password)" == 'server-key-only' ]]
        SS2022_CIPHER='2022-blake3-aes-128-gcm'
        SS2022_ORIGIN_PASSWORD='origin-key'
        [[ "$(ss2022_client_password)" == 'server-key-only:origin-key' ]]
        echo "ALL_BASH_CHECKS_OK"
        """
        res = run_install_sh_snippet(snippet)
        self.assertEqual(res.returncode, 0, f"stdout={res.stdout}\nstderr={res.stderr}")
        self.assertIn("ALL_BASH_CHECKS_OK", res.stdout)

    @unittest.skipUnless(BASH, "set BASH_UNDER_TEST to Git Bash on Windows")
    def test_reality_sni_candidates_and_scanner_invariants(self):
        code = extract_embedded_python_after("scan_reality_sni_candidates()")
        self.assertIn("TLSVersion.TLSv1_3", code)
        self.assertIn('alpn != "h2"', code)

        snippet = """
        IFS=' ' read -r -a pool <<< "$REALITY_SNI_CANDIDATES"
        (( ${#pool[@]} >= 30 ))
        for h in "${pool[@]}"; do
          chain_is_valid_sni "$h"
          case "$h" in
            *google.com|*youtube.com|*github.com|*facebook.com|*twitter.com|*x.com|*wikipedia.org|*discord.com|*telegram.org|*cloudflare.com)
              echo "BLOCKED_OR_CF:$h" >&2
              exit 1
              ;;
          esac
        done
        [[ " ${REALITY_SNI_CANDIDATES} " == *" www.amd.com "* ]]
        [[ " ${REALITY_SNI_CANDIDATES} " == *" www.omron.com "* ]]
        [[ " ${REALITY_SNI_CANDIDATES} " == *" www.roland.com "* ]]
        [[ " ${REALITY_SNI_CANDIDATES} " == *" www.ti.com "* ]]
        # Ensure unreachable target exits cleanly without crashing
        if scan_reality_sni_candidates 1 0.5 "nonexistent.invalid"; then
          exit 1
        fi
        # Ensure vless_uses_local_nginx distinguishes local vs external SNI
        tmp_cfg="$(mktemp)"
        SING_BOX_CFG="$tmp_cfg"
        UUID="11111111-2222-3333-4444-555555555555"
        PUBLIC_KEY="pub"
        VLESS_HANDSHAKE_SERVER=""
        vless_uses_local_nginx
        VLESS_HANDSHAKE_SERVER="127.0.0.1"
        vless_uses_local_nginx
        VLESS_HANDSHAKE_SERVER="www.amd.com"
        ! vless_uses_local_nginx
        VLESS_HANDSHAKE_SERVER="www.omron.com"
        ! vless_uses_local_nginx
        rm -f "$tmp_cfg"
        echo "SNI_CHECKS_OK"
        """
        res = run_install_sh_snippet(snippet)
        self.assertEqual(res.returncode, 0, f"stdout={res.stdout}\nstderr={res.stderr}")
        self.assertIn("SNI_CHECKS_OK", res.stdout)

    @unittest.skipUnless(BASH, "set BASH_UNDER_TEST to Git Bash on Windows")
    def test_sing_box_config_jq_program_structure(self):
        res = run_install_sh_snippet("sing_box_config_jq_program")
        self.assertEqual(res.returncode, 0, res.stderr)
        prog = res.stdout
        self.assertIn('"default_domain_resolver": "local"', prog)
        self.assertIn('"ip_is_private": true', prog)
        self.assertIn('"action": "reject"', prog)
        self.assertIn('"masquerade": $hy2_masquerade', prog)
        self.assertNotIn('"padding_scheme": []', prog)
        self.assertIn('2022-blake3-aes-128-gcm', prog)
        self.assertIn('2022-blake3-aes-256-gcm', prog)

    @unittest.skipUnless(BASH and JQ, "requires both bash and jq")
    def test_sing_box_config_jq_program_invariants(self):
        snippet = """
        jq -n \
          --arg domain "example.com" \
          --arg uuid "11111111-2222-3333-4444-555555555555" \
          --arg private_key "priv" \
          --arg public_key "pub" \
          --arg short_id "abcd1234" \
          --arg vless_sni "example.com" \
          --arg vless_flow "" \
          --arg vless_handshake_server "127.0.0.1" \
          --arg vless_handshake_port "8443" \
          --arg target_port "8443" \
          --arg cert_path "/etc/ssl/fullchain.cer" \
          --arg key_path "/etc/ssl/private.key" \
          --arg hy2_enabled "1" \
          --arg hy2_port "34000" \
          --arg hy2_password "hy2pass" \
          --arg hy2_tls_sni "example.com" \
          --arg hy2_obfs_enabled "0" \
          --arg hy2_obfs_password "" \
          --arg hy2_masquerade "http://127.0.0.1:8443" \
          --arg anytls_enabled "1" \
          --arg anytls_port "35000" \
          --arg anytls_password "anypass" \
          --arg anytls_tls_sni "example.com" \
          --arg ss2022_enabled "1" \
          --arg ss2022_port "36000" \
          --arg ss2022_cipher "2022-blake3-chacha20-poly1305" \
          --arg ss2022_password "chachapass" \
          --arg ss2022_origin_user "origin" \
          --arg ss2022_origin_password "should_omit" \
          --arg argo_enabled "0" \
          --arg argo_local_port "" \
          --arg argo_uuid "" \
          --arg argo_ws_path "" \
          --arg public_listen "::" \
          --argjson vpngate_vless_users '[]' \
          --argjson vpngate_hy2_users '[]' \
          --argjson vpngate_anytls_users '[]' \
          --argjson vpngate_ss2022_users '[]' \
          --argjson vpngate_argo_users '[]' \
          --argjson vpngate_outbounds '[]' \
          --argjson vpngate_rules '[]' \
          --argjson chain_profiles '[]' \
          "$(sing_box_config_jq_program)"
        """
        res = run_install_sh_snippet(snippet)
        self.assertEqual(res.returncode, 0, res.stderr)
        cfg = json.loads(res.stdout)
        self.assertEqual(cfg["dns"]["servers"][0]["type"], "local")
        self.assertEqual(cfg["route"]["default_domain_resolver"], "local")
        self.assertIn({"ip_is_private": True, "action": "reject"}, cfg["route"]["rules"])
        inbounds = {ib["tag"]: ib for ib in cfg["inbounds"]}
        self.assertEqual(inbounds["hy2-in"]["masquerade"], "http://127.0.0.1:8443")
        self.assertNotIn("padding_scheme", inbounds["anytls-in"])
        self.assertNotIn("users", inbounds["ss2022-in"])


if __name__ == "__main__":
    unittest.main()
