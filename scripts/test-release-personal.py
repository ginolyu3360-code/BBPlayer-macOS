import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location("release_personal", Path(__file__).with_name("release-personal.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class PersonalReleaseTests(unittest.TestCase):
    def test_version_is_numeric_and_strictly_stable(self):
        self.assertGreater(release.version_tuple("0.0.10"), release.version_tuple("0.0.9"))
        for invalid in ("v0.0.4", "0.0.4-beta", "0.00.4", "0.0", "0.0.4\n"):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                release.version_tuple(invalid)

    def test_reads_independent_build_numbers_and_checks_update_destination(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            repo, version = "personal-account/BBPlayer-macOS", "0.0.3"
            base = f"https://github.com/{repo}/releases/download/v{version}"
            (folder / release.MAC).write_bytes(b"zip")
            (folder / release.APPCAST).write_text(f"""
                <rss xmlns:s="{release.SPARKLE[1:-1]}"><channel><item>
                <s:version>4</s:version><s:shortVersionString>{version}</s:shortVersionString>
                <enclosure url="{base}/{release.MAC}" length="3" s:edSignature="fixture"/>
                </item></channel></rss>""")
            manifest = dict(applicationId=release.APP_ID, version=version, build=1273,
                            url=f"{base}/{release.APK}")
            (folder / release.ANDROID).write_text(json.dumps(manifest))
            self.assertEqual(release.manifests(folder, repo, version), (4, 1273, "fixture"))
            manifest["url"] = f"https://example.org/{release.APK}"
            (folder / release.ANDROID).write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                release.manifests(folder, repo, version)

    def test_upload_requires_all_assets_and_matching_digests(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            assets = []
            for name in release.FILES:
                data = name.encode()
                (folder / name).write_bytes(data)
                assets.append(dict(name=name, state="uploaded", size=len(data),
                                   digest="sha256:" + hashlib.sha256(data).hexdigest()))
            release.verify_upload({"assets": assets}, folder)
            with self.assertRaises(ValueError):
                release.verify_upload({"assets": assets[1:]}, folder)
            assets[0]["digest"] = "sha256:" + "0" * 64
            with self.assertRaises(ValueError):
                release.verify_upload({"assets": assets}, folder)

    def test_only_own_draft_for_the_same_revision_is_reusable(self):
        marker = "<!-- personal draft -->"
        draft = dict(draft=True, prerelease=False, target_commitish="commit", body=f"Notes\n{marker}\n")
        release.matching_draft(draft, "commit", marker)
        for changed in (dict(draft=False), dict(body="Different release"), dict(target_commitish="other")):
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                release.matching_draft(dict(draft, **changed), "commit", marker)

    def test_latest_is_changed_only_after_checks_pass(self):
        edit = Mock()
        get_latest = Mock(return_value={"id": 2})
        with patch.object(release, "matching_draft"), patch.object(release, "clean_main"), \
                patch.object(release, "verify_upload", side_effect=ValueError("wrong digest")) as verify:
            with self.assertRaises(ValueError):
                release.finish_draft(Mock(), get_latest, edit, 1, "v0.0.4", "commit", "marker", Path("."))
            edit.assert_not_called()
            verify.side_effect = None
            with self.assertRaises(ValueError):
                release.finish_draft(Mock(), get_latest, edit, 1, "v0.0.4", "commit", "marker", Path("."))
            edit.assert_not_called()
            get_latest.return_value = {"id": 1}
            release.finish_draft(Mock(), get_latest, edit, 1, "v0.0.4", "commit", "marker", Path("."))
            edit.assert_called_once_with("edit", "v0.0.4", "--draft=false", "--latest")


if __name__ == "__main__":
    unittest.main()
