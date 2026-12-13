#!/usr/bin/env python3
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

import hashlib
import io
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

import license_review as review


def archive(path, files):
    with tarfile.open(path, "w:gz") as tar:
        for name, text in files.items():
            data = text.encode()
            info = tarfile.TarInfo("./" + name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))


class LicenseReviewTest(unittest.TestCase):
    def test_report(self):
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp)
            header = ",".join(review.HEADER) + "\n"
            archive(out / "buildroot-legal-info.tar.gz", {
                "README": "WARNING: Buildroot source missing\n",
                "manifest.csv": header + 'ffmpeg,6.1.5,LGPL-2.1+,COPYING,ffmpeg.tar.xz,https://example.org,\n'
                + 'firmware,1,unknown,,fw.tar.xz,https://example.org,\n',
                "host-manifest.csv": header + 'buildroot,v1,GPL-2.0+,COPYING,not saved,not saved,\n',
                "buildroot.config": "BR2_SHARED_LIBS=y\n# BR2_PACKAGE_FFMPEG_NONFREE is not set\n",
                "sources/ffmpeg-6.1.5/ffmpeg.tar.xz": "source",
                "licenses/ffmpeg-6.1.5/COPYING": "license",
                "sources/firmware-1/fw.tar.xz": "binary",
                "../../outside": "never extracted",
            })
            archive(out / "portable.tar.gz", {"images/rootfs.squashfs": "binary"})
            review.review(out, "portable.tar.gz", "repo", "tag", "commit")
            text = (out / "license-review.txt").read_text()
            self.assertIn("MANUAL REVIEW REQUIRED", text)
            self.assertIn("WARNING: Buildroot source missing", text)
            self.assertIn("firmware 1: unknown", text)
            self.assertIn("source not recorded", text)
            self.assertIn("BR2_SHARED_LIBS=y", text)
            self.assertNotIn("- ffmpeg 6.1.5:", text)
            self.assertIn("images/rootfs.squashfs", (out / "portable-files.txt").read_text())
            self.assertFalse((out / "outside").exists())
            archive(out / "buildroot-legal-info.tar.gz", {"README": "missing metadata"})
            with self.assertRaises(ValueError):
                review.review(out, "portable.tar.gz", "repo", "tag", "commit")

    def test_bad_manifest(self):
        with self.assertRaises(ValueError):
            review.findings("wrong,columns\nx,y\n", set())
        header = ",".join(review.HEADER) + "\n"
        rows = review.findings(header + 'foo,1,MIT,COPYING,foo.tar,site,\n', set())
        self.assertIn("source not found at expected path", rows[0][-1])
        self.assertIn("license not found at expected path: COPYING", rows[0][-1])

    def test_lock_and_preparation(self):
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp)
            inner_path = out / "inner.tar.gz"
            archive(inner_path, {"create-build.sh": "NERVES_BR_VERSION=2026.05\n"})
            package = out / "fixture.tar"
            with tarfile.open(package, "w") as tar:
                tar.add(inner_path, arcname="contents.tar.gz")
            digest = hashlib.sha256(package.read_bytes()).hexdigest()
            lock = "\n".join(f'  "{p}": {{:hex, :{p}, "1.0.0", "inner", [:mix], [], "hexpm", "{digest}"}},'
                             for p in ("nerves", "nerves_system_br", "nerves_toolchain_test"))
            self.assertEqual(review.buildroot_version(package), "2026.05")
            self.assertEqual(len(review.locked_packages(lock)), 3)
            with self.assertRaises(ValueError):
                review.locked_packages("")
            with patch.object(review.urllib.request, "urlopen",
                              side_effect=lambda *a, **kw: package.open("rb")):
                with self.assertRaises(ValueError):
                    review.download_hex("nerves", "1.0.0", "0" * 64, out / "bad.tar")
                review.download_hex("nerves", "1.0.0", digest, out / "good.tar")
                def git_archive(args, **kwargs):
                    target = next(a.split("=", 1)[1] for a in args if a.startswith("--output="))
                    Path(target).write_bytes(b"system fixture")
                with patch.object(review.subprocess, "check_output", return_value=lock), \
                        patch.object(review.subprocess, "run", side_effect=git_archive):
                    review.prepare(out, "repo", "tag", "commit")
                    dest = out / "source-preparation"
                    self.assertIn("Buildroot 2026.05", (dest / "SOURCE-REVIEW.txt").read_text())
                    self.assertIn("INCOMPLETE", (dest / "SOURCE-REVIEW.txt").read_text())
                    self.assertTrue((dest / "SHA256SUMS").exists())
                    with self.assertRaises(ValueError):
                        review.prepare(out, "repo", "tag", "commit")


if __name__ == "__main__":
    unittest.main()
