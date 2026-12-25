import hashlib
import json
import tempfile
import unittest
from pathlib import Path

import build_update_manifest as m


def _touch(p: Path, data: bytes) -> Path:
    p.write_bytes(data)
    return p


class VersionCodeTest(unittest.TestCase):
    def test_new_encoding_avoid_patch_collision(self):
        self.assertEqual(m.version_code("v1.26.21"), 1_026_021)
        self.assertEqual(m.version_code("1.27.0"), 1_027_000)
        # 旧公式 1.26.100 == 12700 == 1.27.0 冲突；新公式 patch 支持到 999，仍可严格递增
        self.assertLess(m.version_code("v1.26.100"), m.version_code("v1.27.0"))
        self.assertEqual(m.version_code("v1.27.0") - m.version_code("v1.26.999"), 1)
        self.assertGreater(m.version_code("v1.26.21"), 12_621, "必须大于旧公式生成的已安装 versionCode")

    def test_prerelease_suffix_ignored(self):
        self.assertEqual(m.version_code("v1.27.0-beta.1"), 1_027_000)
        self.assertEqual(m.version_code("1.26"), 1_026_000)


class ManifestTest(unittest.TestCase):
    TAG = "v1.26.21"

    def _make_assets(self, d: Path, *, updater=True, windows=True, mobile=True, tv=True, signers=True):
        if windows:
            _touch(d / f"VidNest-Windows-Setup-{self.TAG}.exe", b"setup-exe")
        if updater:
            _touch(d / f"VidNest-Windows-Setup-{self.TAG}.exe.sig", b"MINISIGN-SIG")
        if mobile:
            for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
                _touch(d / f"vidnest-mobile-{self.TAG}-{abi}-release.apk", f"apk-{abi}".encode())
        if tv:
            _touch(d / f"vidnest-tv-{self.TAG}-release.apk", b"tv-apk")
        if signers:
            (d / f"mobile-signers-{self.TAG}.json").write_text(json.dumps({
                f"vidnest-mobile-{self.TAG}-arm64-v8a-release.apk": "aa11",
                f"vidnest-tv-{self.TAG}-release.apk": "bb22",
            }), encoding="utf-8")
        return d

    def test_full_manifest_and_tauri_latest(self):
        with tempfile.TemporaryDirectory() as td:
            d = self._make_assets(Path(td))
            manifest, latest = m.build_manifest(
                self.TAG, d, notes="更新说明", published_at="2026-12-24T12:00:00Z", docker_digest="sha256:abc"
            )
            self.assertEqual(manifest["schema"], 1)
            self.assertEqual(manifest["tag"], self.TAG)
            self.assertEqual(manifest["version"], "1.26.21")
            self.assertFalse(manifest["partial"])
            self.assertEqual(manifest["notes"], "更新说明")
            self.assertEqual(manifest["min_supported_version"], "1.20.0")
            self.assertEqual(manifest["rollout"]["percent"], 100)

            p = manifest["platforms"]
            self.assertEqual(set(p), {
                "windows-x86_64", "android-arm64-v8a", "android-armeabi-v7a", "android-x86_64",
                "android-tv", "web", "docker",
            })
            win = p["windows-x86_64"]
            self.assertTrue(win["url"].endswith(f"/releases/download/{self.TAG}/VidNest-Windows-Setup-{self.TAG}.exe"))
            self.assertEqual(win["updater_url"], win["url"])
            self.assertEqual(win["updater_sha256"], win["sha256"])
            self.assertEqual(win["signature"], "MINISIGN-SIG")
            self.assertEqual(win["sha256"], hashlib.sha256(b"setup-exe").hexdigest())
            self.assertNotIn("mirrors", win)

            arm = p["android-arm64-v8a"]
            self.assertEqual(arm["package"], m.MOBILE_PACKAGE)
            self.assertEqual(arm["version_code"], 1_026_021)
            self.assertEqual(arm["signer_sha256"], "aa11")
            self.assertEqual(arm["sha256"], hashlib.sha256(b"apk-arm64-v8a").hexdigest())
            self.assertEqual(arm["size"], len(b"apk-arm64-v8a"))
            self.assertTrue(arm["url"].endswith(f"/releases/download/{self.TAG}/vidnest-mobile-{self.TAG}-arm64-v8a-release.apk"))
            self.assertEqual(p["android-tv"]["package"], m.TV_PACKAGE)
            self.assertEqual(p["android-tv"]["signer_sha256"], "bb22")
            self.assertTrue(p["android-tv"]["url"].endswith(f"/releases/download/{self.TAG}/vidnest-tv-{self.TAG}-release.apk"))
            self.assertEqual(p["web"]["build_id"], self.TAG)
            self.assertEqual(p["docker"], {"image": m.IMAGE, "tag": self.TAG, "digest": "sha256:abc"})

            self.assertIsNotNone(latest)
            self.assertEqual(latest["version"], "1.26.21")
            self.assertEqual(latest["pub_date"], "2026-12-24T12:00:00Z")
            w = latest["platforms"]["windows-x86_64"]
            self.assertEqual(w["signature"], "MINISIGN-SIG")
            self.assertTrue(w["url"].endswith(f"VidNest-Windows-Setup-{self.TAG}.exe"))

    def test_cdn_urls_with_github_mirrors(self):
        with tempfile.TemporaryDirectory() as td:
            d = self._make_assets(Path(td))
            manifest, latest = m.build_manifest(self.TAG, d, cdn_base="https://cdn.example.com/vidnest/")
            win = manifest["platforms"]["windows-x86_64"]
            self.assertEqual(win["url"], f"https://cdn.example.com/vidnest/{self.TAG}/VidNest-Windows-Setup-{self.TAG}.exe")
            self.assertEqual(win["mirrors"], [
                f"https://github.com/{m.REPO}/releases/download/{self.TAG}/VidNest-Windows-Setup-{self.TAG}.exe"
            ])
            self.assertTrue(win["updater_url"].startswith(f"https://cdn.example.com/vidnest/{self.TAG}/"))
            self.assertTrue(latest["platforms"]["windows-x86_64"]["url"].startswith("https://cdn.example.com/vidnest/"))
            apk = manifest["platforms"]["android-arm64-v8a"]
            self.assertTrue(apk["url"].startswith("https://cdn.example.com/"))
            self.assertEqual(len(apk["mirrors"]), 1)

    def test_legacy_nsis_zip_updater_artifact_supported(self):
        with tempfile.TemporaryDirectory() as td:
            d = self._make_assets(Path(td), updater=False)
            _touch(d / "VidNest_1.26.21_x64-setup.nsis.zip", b"updater-zip")
            _touch(d / "VidNest_1.26.21_x64-setup.nsis.zip.sig", b"ZIP-SIG")
            manifest, latest = m.build_manifest(self.TAG, d)
            self.assertIsNotNone(latest)
            self.assertEqual(latest["platforms"]["windows-x86_64"]["signature"], "ZIP-SIG")
            self.assertTrue(manifest["platforms"]["windows-x86_64"]["updater_url"].endswith(".nsis.zip"))

    def test_partial_release_omits_missing_platforms_and_updater(self):
        with tempfile.TemporaryDirectory() as td:
            # Windows exe 缺失 + Android/TV 缺失
            d = self._make_assets(Path(td), windows=False, mobile=False, tv=False, updater=True, signers=False)
            manifest, latest = m.build_manifest(self.TAG, d)
            self.assertIsNone(latest)
            self.assertNotIn("windows-x86_64", manifest["platforms"])
            self.assertNotIn("android-tv", manifest["platforms"])
            self.assertNotIn("android-arm64-v8a", manifest["platforms"])
            self.assertIn("web", manifest["platforms"])
            self.assertIn("docker", manifest["platforms"])
            self.assertTrue(manifest["partial"])

        with tempfile.TemporaryDirectory() as td:
            # updater 签名缺失：仍有手动安装包条目，latest.json 不生成 → partial
            d = self._make_assets(Path(td), updater=False)
            manifest, latest = m.build_manifest(self.TAG, d)
            self.assertIsNone(latest)
            self.assertIn("windows-x86_64", manifest["platforms"])
            self.assertNotIn("signature", manifest["platforms"]["windows-x86_64"])
            self.assertTrue(manifest["partial"])

    def test_rollout_clamped_and_write_outputs(self):
        with tempfile.TemporaryDirectory() as td:
            d = self._make_assets(Path(td))
            mf, latest = m.build_manifest(self.TAG, d, rollout_percent=999, channel="stable")
            self.assertEqual(mf["rollout"]["percent"], 100)
            out = Path(td) / "out"
            files = m.write_outputs(out, mf, latest)
            self.assertEqual([p.name for p in files], [
                "update-manifest.json", f"update-manifest-{self.TAG}.json",
                "latest.json", f"latest-{self.TAG}.json",
            ])
            loaded = json.loads(files[0].read_text(encoding="utf-8"))
            self.assertEqual(loaded["tag"], self.TAG)
            # 带版本副本必须与固定入口内容完全一致，且文件名带版本号
            self.assertEqual(files[0].read_text(encoding="utf-8"), files[1].read_text(encoding="utf-8"))
            self.assertEqual(files[2].read_text(encoding="utf-8"), files[3].read_text(encoding="utf-8"))

    def test_write_outputs_without_latest_only_writes_manifest_pair(self):
        with tempfile.TemporaryDirectory() as td:
            d = self._make_assets(Path(td), updater=False)
            mf, latest = m.build_manifest(self.TAG, d)
            self.assertIsNone(latest)
            files = m.write_outputs(Path(td) / "out", mf, latest)
            self.assertEqual([p.name for p in files], ["update-manifest.json", f"update-manifest-{self.TAG}.json"])


if __name__ == "__main__":
    unittest.main()
