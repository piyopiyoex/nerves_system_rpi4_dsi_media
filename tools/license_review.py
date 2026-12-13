#!/usr/bin/env python3
# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

"""配布資料の調査・準備。ライセンスの適合性は判定しない。"""

import argparse
import csv
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request

HEADER = ["PACKAGE", "VERSION", "LICENSE", "LICENSE FILES",
          "SOURCE ARCHIVE", "SOURCE SITE", "DEPENDENCIES WITH LICENSES"]
METADATA = {"README", "manifest.csv", "host-manifest.csv", "buildroot.config"}
LIMIT = 8 * 1024 * 1024


def inventory(path, wanted=()):
    """archive 内の通常ファイルを調査する。展開先の path は使用しない。"""
    names, regular, metadata = set(), set(), {}
    with tarfile.open(path, "r|gz") as archive:
        for member in archive:
            name = member.name.removeprefix("./")
            if name in names and name in wanted:
                raise ValueError(f"重複した metadata: {name}")
            names.add(name)
            if not member.isfile():
                continue
            regular.add(name)
            if name in wanted:
                if member.size > LIMIT:
                    raise ValueError(f"metadata が大きすぎます: {name}")
                metadata[name] = archive.extractfile(member).read().decode("utf-8")
    if set(wanted) - metadata.keys():
        raise ValueError(f"metadata が不足: {sorted(set(wanted) - metadata.keys())}")
    return names, regular, metadata


def findings(text, regular, host=False):
    reader = csv.DictReader(io.StringIO(text), strict=True)
    if reader.fieldnames != HEADER:
        raise ValueError("manifest の列が想定と異なります")
    rows = list(reader)
    if not rows:
        raise ValueError("manifest が空です")
    result = []
    for row in rows:
        if None in row or any(v is None for v in row.values()) or not row["PACKAGE"]:
            raise ValueError("manifest の行が不正です")
        package, version = row["PACKAGE"], row["VERSION"]
        directory = package + ("-" + version if version else "")
        sources = "host-sources" if host else "sources"
        licenses = "host-licenses" if host else "licenses"
        license_name = row["LICENSE"]
        source = row["SOURCE ARCHIVE"]
        flags = []
        if not source or source.lower() == "not saved":
            flags.append("source not recorded")
        elif f"{sources}/{directory}/{source}" not in regular:
            flags.append("source not found at expected path")
        if not row["LICENSE FILES"].strip():
            flags.append("license files not specified")
        for name in row["LICENSE FILES"].split():
            if f"{licenses}/{directory}/{name}" not in regular:
                flags.append(f"license not found at expected path: {name}")
        if not license_name or re.search(r"unknown|proprietary|nonfree|non-free", license_name, re.I):
            flags.append("license requires manual review")
        if "firmware" in package or "toolchain" in package:
            flags.append("redistribution / binary corresponding sources require manual review")
        if flags:
            result.append((package, version, license_name, source, row["SOURCE SITE"], flags))
    return result


def write_atomic(path, text):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent,
                                     prefix=".license-", delete=False) as tmp:
        name = tmp.name
        try:
            tmp.write(text)
            tmp.close()
            os.replace(name, path)
        finally:
            if os.path.exists(name):
                os.unlink(name)


def review(out, portable, repo, tag, commit):
    names, regular, metadata = inventory(out / "buildroot-legal-info.tar.gz", METADATA)
    portable_names, _, _ = inventory(out / portable)
    lines = [f"Repository: {repo}", f"Tag: {tag}", f"Commit: {commit}",
             "Status: MANUAL REVIEW REQUIRED",
             "archive の収録確認であり、対応ソースの完全性・再配布許諾・法的適合性は未判定。",
             "", "=== Buildroot warnings ==="]
    warnings = [s for s in metadata["README"].splitlines() if s.startswith("WARNING:")]
    lines.extend(warnings or ["明示的な WARNING 行なし（適合性を保証しない）"])
    lines += ["", "=== Package review candidates ===",
              "manifest の通常の path 規則に基づく候補。例外や別配布先は人が確認する。"]
    for title, host in (("manifest.csv", False), ("host-manifest.csv", True)):
        lines.append(f"[{title}]")
        for pkg, ver, lic, src, site, flags in findings(metadata[title], regular, host):
            lines.append(f"- {pkg} {ver}: {lic or '(empty)'}; source={src}; site={site}")
            lines.extend(f"  - {flag}" for flag in flags)
    lines += ["", "=== Licensing-related Buildroot configuration ==="]
    options = [s for s in metadata["buildroot.config"].splitlines()
               if re.match(r"^(# )?BR2_(PACKAGE_FFMPEG|STATIC_LIBS|SHARED_LIBS|SHARED_STATIC_LIBS)", s)]
    lines.extend(options or ["該当設定なし（要確認）"])
    lines += ["", "=== Manual checks ===",
              "- Buildroot 本体・Nerves の patch / build scripts・toolchain の対応ソース",
              "- firmware の実際の収録ファイルとライセンス条件（元 archive 全体も対象）",
              "- FFmpeg の実バイナリの buildconf / linkage、ライセンス表示と LGPL 条件",
              "- portable archive 内の filesystem image は未展開。内側の内容は別途確認する。",
              "- 追加 asset、対応ソース提供方法・実機結果・公開判断は手動確認。",
              "- コーデックの特許等は OSS ライセンスとは別に確認する。"]
    # 制御文字がある名前は JSON 表記にする。archive の path を展開に使わない。
    def listing(items):
        return "".join((s if s.isprintable() else json.dumps(s, ensure_ascii=False)) + "\n"
                       for s in sorted(items))
    write_atomic(out / "legal-info-files.txt", listing(names))
    write_atomic(out / "portable-files.txt", listing(portable_names))
    write_atomic(out / "license-review.txt", "\n".join(lines) + "\n")
    print(out / "license-review.txt")


def locked_packages(lock):
    """タグの mix.lock の Hex 外部 checksum を使用する。未知の形式は停止する。"""
    result = {}
    pattern = (r'^\s*"([a-z0-9_]+)": \{:hex, :([a-z0-9_]+), '
               r'"([0-9][0-9A-Za-z.+-]*)", .*"hexpm", "([0-9a-f]{64})"\},?\s*$')
    for line in lock.splitlines():
        match = re.fullmatch(pattern, line)
        if match:
            key, package, version, digest = match.groups()
            if key != package:
                continue
            if package in ("nerves", "nerves_system_br") or package.startswith("nerves_toolchain_"):
                if package in result:
                    raise ValueError("重複した lock entry")
                result[package] = (version, digest)
    if not {"nerves", "nerves_system_br"} <= result.keys() or sum(
            p.startswith("nerves_toolchain_") for p in result) != 1:
        raise ValueError("タグの Nerves / Buildroot / toolchain の lock entry を確認できません")
    return result


def download_hex(package, version, digest, destination):
    url = f"https://repo.hex.pm/tarballs/{package}-{version}.tar"
    with urllib.request.urlopen(url, timeout=60) as response, destination.open("wb") as file:
        shutil.copyfileobj(response, file)
    with destination.open("rb") as file:
        actual = hashlib.file_digest(file, "sha256").hexdigest()
    if actual != digest:
        raise ValueError(f"Hex lock checksum 不一致: {package}")
    return url


def buildroot_version(package):
    with tarfile.open(package, "r:") as outer:
        contents = outer.getmember("contents.tar.gz")
        if not contents.isfile():
            raise ValueError("Hex contents が通常ファイルではありません")
        with tarfile.open(fileobj=outer.extractfile(contents), mode="r|gz") as inner:
            for member in inner:
                if member.name.removeprefix("./") == "create-build.sh":
                    if not member.isfile() or member.size > LIMIT:
                        raise ValueError("create-build.sh が不正です")
                    text = inner.extractfile(member).read().decode("utf-8")
                    matches = re.findall(r"^NERVES_BR_VERSION=([0-9A-Za-z.-]+)$", text, re.M)
                    if len(matches) == 1:
                        return matches[0]
                    break
    raise ValueError("Buildroot version を確認できません")


def prepare(out, repo, tag, commit):
    # 現在の checkout ではなく、release CI で確認した commit を使う。
    lock = subprocess.check_output(["git", "show", f"{commit}:mix.lock"], text=True)
    packages = locked_packages(lock)
    dest = out / "source-preparation"
    if dest.exists() or dest.is_symlink():
        raise ValueError(f"既存の準備資料は上書きしません: {dest}")
    with tempfile.TemporaryDirectory(dir=out, prefix=".source-") as tmp:
        staging = Path(tmp) / "source-preparation"
        staging.mkdir()
        source = staging / "system-source.tar.gz"
        subprocess.run(["git", "archive", "--format=tar.gz", f"--output={source}",
                        f"--prefix={tag}/", commit], check=True)
        (staging / "mix.lock").write_text(lock, encoding="utf-8")
        lines = [f"Repository: {repo}", f"Tag: {tag}", f"Commit: {commit}",
                 "Status: INCOMPLETE - MANUAL REVIEW REQUIRED",
                 "配布用の承認済み archive ではない。", "",
                 "=== Collected source inputs ===",
                 f"- system-source.tar.gz: git archive {commit}"]
        for pkg, (ver, digest) in sorted(packages.items()):
            filename = f"{pkg}-{ver}.tar"
            url = download_hex(pkg, ver, digest, staging / filename)
            lines.append(f"- {filename}: {url} (Hex lock SHA-256 verified)")
        br_ver = buildroot_version(staging / f"nerves_system_br-{packages['nerves_system_br'][0]}.tar")
        tc, (tc_ver, _) = next((p, v) for p, v in packages.items() if p.startswith("nerves_toolchain_"))
        lines += ["", "=== Still to obtain / verify ===",
                  f"- Buildroot {br_ver}: https://buildroot.org/downloads/ (exact source archive and patches)",
                  f"- {tc} {tc_ver}: https://github.com/nerves-project/toolchains/tree/v{tc_ver}",
                  "  Hex toolchain package は wrapper。コンパイラ等の対応ソース、Crosstool-NG、patch、設定は別途取得・確認。",
                  "- firmware archive 全体と portable 内の個別ファイルの再配布条件。",
                  "- 全対象の license notice、ソース・設定・patch の対応関係と配布方法。"]
        (staging / "SOURCE-REVIEW.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
        checksums = []
        for path in sorted(staging.iterdir()):
            with path.open("rb") as file:
                checksums.append(f"{hashlib.file_digest(file, 'sha256').hexdigest()}  {path.name}")
        (staging / "SHA256SUMS").write_text("\n".join(checksums) + "\n", encoding="utf-8")
        # ローカル資料のみ。既存の準備先は変更しない。
        if dest.exists() or dest.is_symlink():
            raise ValueError(f"既存の準備資料は上書きしません: {dest}")
        staging.rename(dest)
    print(dest / "SOURCE-REVIEW.txt")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["review", "prepare"])
    parser.add_argument("out", type=Path)
    parser.add_argument("portable")
    parser.add_argument("repo")
    parser.add_argument("tag")
    parser.add_argument("commit")
    args = parser.parse_args()
    try:
        if args.mode == "review":
            review(args.out, args.portable, args.repo, args.tag, args.commit)
        else:
            prepare(args.out, args.repo, args.tag, args.commit)
    except (ValueError, OSError, csv.Error, tarfile.TarError, subprocess.CalledProcessError,
            KeyError, EOFError) as exc:
        parser.exit(1, f"エラー: {exc}\n")


if __name__ == "__main__":
    main()
