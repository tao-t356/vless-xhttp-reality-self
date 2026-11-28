import argparse
import ipaddress
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from alpine_nat_config import dns_name, generate, port, profile, public_host


class AlpineNatTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.output = Path(tmp.name) / "new-config"
        self.args = argparse.Namespace(
            sni="reality.example.com", public_host="2001:db8::1", public_port=8443,
            listen=ipaddress.ip_address("0.0.0.0"), listen_port=15443, out_dir=self.output, sing_box="sing-box",
        )

    def test_profile_uses_internal_and_external_ports(self):
        config, uri = profile(self.args, "private", "public", "test-uuid", "1234")
        inbound = config["inbounds"][0]
        self.assertEqual(inbound["listen_port"], 15443)
        self.assertEqual(inbound["tls"]["reality"]["private_key"], "private")
        endpoint = urlsplit(uri)
        self.assertEqual(endpoint.hostname, "2001:db8::1")
        self.assertEqual(endpoint.port, 8443)
        self.assertEqual(parse_qs(endpoint.query)["pbk"], ["public"])
        self.assertNotIn("private", uri)

    def test_input_rejects_invalid_endpoints(self):
        for operation, value in ((port, "65536"), (dns_name, "https://bad"), (public_host, "fe80::1%eth0")):
            with self.subTest(value=value), self.assertRaises(argparse.ArgumentTypeError):
                operation(value)

    @patch("alpine_nat_config.shutil.which", return_value="sing-box")
    @patch("alpine_nat_config.reality_keys", return_value=("private", "public"))
    @patch("alpine_nat_config.subprocess.run")
    def test_generate_checks_before_leaving_files(self, run, _keys, _binary):
        run.side_effect = subprocess.CalledProcessError(1, "sing-box")
        with self.assertRaises(subprocess.CalledProcessError):
            generate(self.args)
        self.assertFalse(self.output.exists())
        run.side_effect = None
        generate(self.args)
        server = self.output / "sing-box.json"
        client = self.output / "client-uri.txt"
        self.assertEqual(run.call_args.args[0][1:], ["check", "-c", str(server.resolve())])
        self.assertEqual(json.loads(server.read_text())["inbounds"][0]["listen_port"], 15443)
        self.assertNotIn("private", client.read_text())
        if os.name == "posix":
            self.assertEqual(server.stat().st_mode & 0o777, 0o600)
            self.assertEqual(client.stat().st_mode & 0o777, 0o600)
            self.assertEqual(self.output.stat().st_mode & 0o777, 0o700)
        with self.assertRaises(FileExistsError):
            generate(self.args)
