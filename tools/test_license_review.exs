# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

Code.require_file("license_review.exs", __DIR__)
Code.require_file("toolchain_review.exs", __DIR__)
ExUnit.start()

defmodule ReleaseLicenseReviewTest do
  use ExUnit.Case, async: false
  alias ReleaseLicenseReview, as: Review

  @header "PACKAGE,VERSION,LICENSE,LICENSE FILES,SOURCE ARCHIVE,SOURCE SITE,DEPENDENCIES WITH LICENSES\n"

  setup do
    tmp = Review.command!("mktemp", ["-d"]) |> String.trim()
    on_exit(fn -> File.rm_rf!(tmp) end)
    %{tmp: tmp}
  end

  defp archive(path, files) do
    root = Review.command!("mktemp", ["-d"]) |> String.trim()

    try do
      for {name, content} <- files do
        file = Path.join(root, name)
        File.mkdir_p!(Path.dirname(file))
        File.write!(file, content)
      end

      Review.command!("tar", ["-czf", path, "-C", root, "."])
    after
      File.rm_rf!(root)
    end
  end

  test "CSV accepts comma and escaped quote, rejects malformed input" do
    assert Review.csv_line(~S("a","b,c","d""e",)) == ["a", "b,c", "d\"e", ""]
    assert Review.csv_line("a,b,,") == ["a", "b", "", ""]
    assert_raise RuntimeError, fn -> Review.csv_line(~S("a"x,b)) end
    assert_raise RuntimeError, fn -> Review.findings("wrong,columns\nx,y\n", MapSet.new()) end
    assert_raise RuntimeError, fn -> Review.findings(@header <> "foo,1,MIT\n", MapSet.new()) end

    [{_, _, _, _, _, flags}] =
      Review.findings(@header <> "foo,1,MIT,COPYING,foo.tar,site,\n", MapSet.new())

    assert "source not found at expected path" in flags
    assert "license not found at expected path: COPYING" in flags
  end

  test "report includes warnings, missing sources and config, without extraction", %{tmp: tmp} do
    legal = Path.join(tmp, "buildroot-legal-info.tar.gz")
    archive(legal, %{
      "README" => "WARNING: Buildroot source missing\n",
      "manifest.csv" => @header <>
        "ffmpeg,6.1.5,LGPL-2.1+,COPYING,ffmpeg.tar.xz,https://example.org,\n" <>
        "firmware,1,unknown,,fw.tar.xz,https://example.org,\n",
      "host-manifest.csv" => @header <> "buildroot,v1,GPL-2.0+,COPYING,not saved,not saved,\n",
      "buildroot.config" => "BR2_SHARED_LIBS=y\n# BR2_PACKAGE_FFMPEG_NONFREE is not set\n",
      "sources/ffmpeg-6.1.5/ffmpeg.tar.xz" => "source",
      "licenses/ffmpeg-6.1.5/COPYING" => "license",
      "sources/firmware-1/fw.tar.xz" => "binary"
    })
    archive(Path.join(tmp, "portable.tar.gz"), %{"images/rootfs.squashfs" => "binary"})
    Review.review(tmp, "portable.tar.gz", "repo", "tag", "commit")
    report = File.read!(Path.join(tmp, "license-review.txt"))
    assert report =~ "MANUAL REVIEW REQUIRED"
    assert report =~ "WARNING: Buildroot source missing"
    assert report =~ "firmware 1: unknown"
    assert report =~ "source not recorded"
    assert report =~ "BR2_SHARED_LIBS=y"
    refute report =~ "- ffmpeg 6.1.5:"
    assert File.read!(Path.join(tmp, "portable-files.txt")) =~ "images/rootfs.squashfs"
    refute File.exists?(Path.join(tmp, "images"))
    archive(legal, %{"README" => "missing metadata"})
    assert_raise RuntimeError, fn -> Review.review(tmp, "portable.tar.gz", "repo", "tag", "commit") end
  end

  test "symlink is not a regular source or metadata", %{tmp: tmp} do
    root = Path.join(tmp, "root")
    File.mkdir!(root)
    File.write!(Path.join(root, "real"), "content")
    File.ln_s!("real", Path.join(root, "README"))
    path = Path.join(tmp, "link.tar.gz")
    Review.command!("tar", ["-czf", path, "-C", root, "."])
    entries = Review.inventory(path)
    assert Enum.any?(entries, &(&1.name == "README" and not &1.regular))
    assert_raise RuntimeError, fn -> Review.member!(path, entries, "README") end
  end

  test "Buildroot host and target source hard links are both available", %{tmp: tmp} do
    root = Path.join(tmp, "legal")
    source = "sources/ncurses-6.6/ncurses.tar.gz"
    host = "host-sources/ncurses-6.6/ncurses.tar.gz"

    for name <- [source, host] do
      File.mkdir_p!(Path.dirname(Path.join(root, name)))
    end

    File.write!(Path.join(root, source), "same source")
    Review.command!("ln", [Path.join(root, source), Path.join(root, host)])

    for order <- [[source, host], [host, source]] do
      path = Path.join(tmp, "hardlinks.tar.gz")
      Review.command!("tar", ["-czf", path, "-C", root | Enum.map(order, &("./" <> &1))])
      entries = Review.inventory(path)
      assert Enum.count(entries, & &1.regular) == 1
      assert Enum.any?(entries, &is_binary(&1.hardlink))
      available = Review.available_files(entries)
      assert MapSet.member?(available, source)
      assert MapSet.member?(available, host)

      manifest = @header <> "ncurses,6.6,MIT,,ncurses.tar.gz,site,\n"

      for is_host <- [false, true] do
        [{_, _, _, _, _, flags}] = Review.findings(manifest, available, is_host)
        refute "source not found at expected path" in flags
        assert "license files not specified" in flags
      end
    end
  end

  test "broken, circular, ambiguous and unsafe hard links remain unavailable" do
    regular = fn name -> %{name: name, regular: true, hardlink: nil} end
    link = fn name, target -> %{name: name, regular: false, hardlink: target} end

    entries = [
      regular.("source"),
      regular.("duplicate"),
      regular.("duplicate"),
      link.("valid", "source"),
      link.("chain", "valid"),
      link.("missing", "absent"),
      link.("cycle-a", "cycle-b"),
      link.("cycle-b", "cycle-a"),
      link.("ambiguous", "duplicate"),
      link.("unsafe", "../source"),
      link.("absolute", "/source"),
      link.("escaped", "source\\n"),
      %{name: "symlink", regular: false, hardlink: nil},
      link.("via-symlink", "symlink")
    ]

    assert Review.available_files(entries) == MapSet.new(["source", "valid", "chain"])
  end

  test "tagged source preparation verifies checksums and refuses overwrite", %{tmp: tmp} do
    inner = Path.join(tmp, "contents.tar.gz")
    archive(inner, %{"create-build.sh" => "NERVES_BR_VERSION=2026.05\n"})
    package = Path.join(tmp, "fixture.tar")
    Review.command!("tar", ["-cf", package, "-C", tmp, "contents.tar.gz"])
    digest = Review.digest!(package)
    assert Review.buildroot_version(package) == "2026.05"
    assert_raise RuntimeError, fn -> Review.verify_digest!(package, String.duplicate("0", 64)) end

    lock = Enum.map_join(["nerves", "nerves_system_br", "nerves_toolchain_test"], "\n", fn pkg ->
      ~s(  "#{pkg}": {:hex, :#{pkg}, "1.0.0", "inner", [:mix], [], "hexpm", "#{digest}"},)
    end)
    assert map_size(Review.locked_packages(lock)) == 3
    assert_raise RuntimeError, fn -> Review.locked_packages("") end

    repo = Path.join(tmp, "repo")
    out = Path.join(tmp, "out")
    File.mkdir!(repo)
    File.mkdir!(out)

    File.cd!(repo, fn ->
      Review.command!("git", ["init", "-q"])
      File.write!("mix.lock", lock)
      Review.command!("git", ["add", "mix.lock"])
      Review.command!("git", ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "fixture"])
      commit = Review.command!("git", ["rev-parse", "HEAD"]) |> String.trim()
      File.write!("mix.lock", "different checkout")

      download = fn _, _, _, dest ->
        File.cp!(package, dest)
        "https://example.invalid/fixture"
      end

      Review.prepare(out, "repo", "tag", commit, download)
      dest = Path.join(out, "source-preparation")
      assert File.read!(Path.join(dest, "mix.lock")) == lock
      assert File.read!(Path.join(dest, "SOURCE-REVIEW.txt")) =~ "Buildroot 2026.05"
      assert File.read!(Path.join(dest, "SOURCE-REVIEW.txt")) =~ "INCOMPLETE"
      assert File.exists?(Path.join(dest, "SHA256SUMS"))
      assert_raise RuntimeError, fn -> Review.prepare(out, "repo", "tag", commit, download) end

      failed = Path.join(tmp, "failed")
      File.mkdir!(failed)
      corrupt = fn _, _, _, dest ->
        File.write!(dest, "bad")
        "https://example.invalid/fixture"
      end
      assert_raise RuntimeError, fn -> Review.prepare(failed, "repo", "tag", commit, corrupt) end
      assert File.ls!(failed) == []
    end)
  end
  test "Buildroot supplement reuses pinned inputs and verifies cache, checksums and identity", %{tmp: tmp} do
    inner = Path.join(tmp, "contents.tar.gz")
    archive(inner, %{
      "create-build.sh" => "NERVES_BR_VERSION=2026.05\n",
      "scripts/download-buildroot.sh" => "download",
      "scripts/buildroot-state.sh" => "state",
      "patches/buildroot/0001-test.patch" => "patch"
    })
    package = Path.join(tmp, "fixture.tar")
    Review.command!("tar", ["-cf", package, "-C", tmp, "contents.tar.gz"])
    digest = Review.digest!(package)
    lock = Enum.map_join(["nerves", "nerves_system_br", "nerves_toolchain_test"], "\n", fn pkg ->
      ~s(  "#{pkg}": {:hex, :#{pkg}, "1.0.0", "inner", [:mix], [], "hexpm", "#{digest}"},)
    end)

    fixture = Path.join(tmp, "buildroot-2026.05.tar.gz")
    archive(fixture, %{"buildroot-2026.05/COPYING" => "GPL fixture"})
    expected = Review.digest!(fixture)
    repo = Path.join(tmp, "repo")
    out = Path.join(tmp, "out")
    File.mkdir!(repo)
    File.mkdir!(out)
    archive(Path.join(out, "buildroot-legal-info.tar.gz"), %{"buildroot.config" => "BR2_SHARED_LIBS=y\n"})

    File.cd!(repo, fn ->
      Review.command!("git", ["init", "-q"])
      File.write!("mix.lock", lock)
      Review.command!("git", ["add", "mix.lock"])
      Review.command!("git", ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "fixture"])
      commit = Review.command!("git", ["rev-parse", "HEAD"]) |> String.trim()
      hex = fn _, _, _, dest -> File.cp!(package, dest); "fixture" end
      fetch = fn url, dest ->
        if String.ends_with?(url, ".sign"), do: File.write!(dest, "signature fixture"), else: File.cp!(fixture, dest)
      end

      Review.prepare(out, "repo", "tag", commit, hex)
      original = Path.join(out, "source-preparation/SHA256SUMS")
      before = File.read!(original)
      opts = [trusted_digest: nil, cache: tmp, download: fetch, hex_download: hex]
      Review.prepare_all(out, "repo", "tag", commit, opts)
      dest = Path.join(out, "buildroot-source-preparation")
      report = File.read!(Path.join(dest, "BUILDROOT-REVIEW.txt"))
      assert report =~ "UNVERIFIED"
      assert report =~ "matched local build cache"
      assert File.read!(Path.join(dest, "COPYING")) == "GPL fixture"
      assert File.read!(Path.join(dest, "NERVES-BR-FILES.txt")) =~ "patches/buildroot/0001-test.patch"
      assert File.read!(original) == before

      offline = fn _, _ -> flunk("unexpected Buildroot download") end
      opts = Keyword.merge(opts, download: offline, trusted_digest: expected)
      Review.prepare_all(out, "repo", "tag", commit, opts)
      assert File.read!(Path.join(dest, "BUILDROOT-REVIEW.txt")) == report

      assert_raise RuntimeError, fn ->
        Review.prepare_all(out, "repo", "tag", commit, Keyword.put(opts, :trusted_digest, String.duplicate("0", 64)))
      end

      File.write!(fixture, "different cache")
      assert_raise RuntimeError, fn -> Review.prepare_all(out, "repo", "tag", commit, opts) end
      File.write!(Path.join(dest, "COPYING"), "tampered")
      assert_raise RuntimeError, fn -> Review.prepare_all(out, "repo", "tag", commit, opts) end
    end)
  end
  test "toolchain sources use resolved versions and pinned checksum metadata", %{tmp: tmp} do
    alias ReleaseToolchainReview, as: Toolchain
    readme = """
    | GCC | 15.3.0 | `GPL-3.0-or-later` |
    | binutils | 2.46.1 | `GPL-3.0-or-later` |
    | Linux headers | 6.0.12 | `GPL-2.0-only WITH Linux-syscall-note` |
    | glibc | 2.43 | `LGPL-2.1-or-later` |
    """
    config = """
    CT_GCC_VERSION="15.3.0"
    CT_BINUTILS_VERSION="2.46.1"
    CT_LINUX_VERSION="6.0.12"
    CT_GLIBC_VERSION="2.43"
    CT_EXTRA_VERSION="1"
    """
    {components, extra} = Toolchain.components(readme, config)
    assert length(components) == 4
    assert extra == ["CT_EXTRA_VERSION"]
    assert_raise RuntimeError, fn -> Toolchain.components(readme, String.replace(config, "15.3.0", "15.2.0")) end

    source = Path.join(tmp, "gcc-15.3.0.tar.xz")
    File.write!(source, "fixture")
    digest = Review.digest!(source)
    checksum = "sha256 gcc-15.3.0.tar.xz #{digest}\n"
    spec = Toolchain.source_spec("gcc", "15.3.0", "GPL", checksum)
    assert spec.url == "https://ftp.gnu.org/gnu/gcc/gcc-15.3.0/gcc-15.3.0.tar.xz"
    assert spec.sha == digest
    assert_raise RuntimeError, fn -> Toolchain.source_spec("gcc", "15.3.0", "GPL", checksum <> checksum) end
    assert_raise RuntimeError, fn -> Toolchain.source_spec("gcc", "15.3.0", "GPL", "") end

    dest = Path.join(tmp, "copy")
    Toolchain.collect_source!(spec, dest, [tmp], fn _, _ -> flunk("unexpected download") end)
    assert File.read!(dest) == "fixture"
    Toolchain.collect_source!(spec, dest, [], fn _, file -> File.write!(file, "fixture") end)
    assert_raise RuntimeError, fn ->
      Toolchain.collect_source!(spec, dest, [], fn _, file -> File.write!(file, "corrupt") end)
    end
  end
  test "toolchain preparation reads original nested binary and reuses verified materials", %{tmp: tmp} do
    alias ReleaseToolchainReview, as: Toolchain
    pkg = "nerves_toolchain_test"
    pin = String.duplicate("a", 40)
    version = "1.0.0"
    readme = """
    | GCC | 15.3.0 | `GPL-3.0-or-later` |
    | binutils | 2.46.1 | `GPL-3.0-or-later` |
    | Linux headers | 6.0.12 | `GPL-2.0-only WITH Linux-syscall-note` |
    | glibc | 2.43 | `LGPL-2.1-or-later` |
    """
    config = """
    CT_GCC_VERSION="15.3.0"
    CT_BINUTILS_VERSION="2.46.1"
    CT_LINUX_VERSION="6.0.12"
    CT_GLIBC_VERSION="2.43"
    """
    inner = Path.join(tmp, "contents.tar.gz")
    archive(inner, %{"build.sh" => ~s(CTNG_TAG="#{pin}"\n), "README.md" => readme})
    wrapper = Path.join(tmp, "wrapper.tar")
    Review.command!("tar", ["-cf", wrapper, "-C", tmp, "contents.tar.gz"])
    digest = Review.digest!(wrapper)
    lock = Enum.map_join(["nerves", "nerves_system_br", pkg], "\n", fn name ->
      ~s(  "#{name}": {:hex, :#{name}, "#{version}", "inner", [:mix], [], "hexpm", "#{digest}"},)
    end)

    binary_root = Path.join(tmp, "binary-root")
    File.mkdir_p!(Path.join(binary_root, pkg))
    for {name, value} <- [{"ct-ng.config", config}, {"ct-ng.defconfig", "CT_ARCH_ARM=y\n"}, {"nerves-toolchain.tag", version <> "\n"}] do
      File.write!(Path.join([binary_root, pkg, name]), value)
    end
    binary_name = "#{pkg}-linux_x86_64-#{version}-ABCDEF.tar.xz"
    binary = Path.join(tmp, binary_name)
    Review.command!("tar", ["-cJf", binary, "-C", binary_root, pkg])
    out = Path.join(tmp, "out")
    File.mkdir_p!(Path.join(out, "source-preparation"))
    File.cp!(wrapper, Path.join([out, "source-preparation", "#{pkg}-#{version}.tar"]))
    legal = Path.join(out, "buildroot-legal-info.tar.gz")
    archive(legal, %{
      "manifest.csv" => @header <> "toolchain-external-custom,,unknown,,#{binary_name},site,\n",
      "sources/toolchain-external-custom/#{binary_name}" => File.read!(binary)
    })

    component_fixture = Path.join(tmp, "source-fixture")
    File.write!(component_fixture, "component data")
    source_digest = Review.digest!(component_fixture)
    {components, []} = Toolchain.components(readme, config)
    ctng = Path.join(tmp, "ctng.tar.gz")
    archive(ctng, Map.new(components, fn {name, v, _} ->
      {"crosstool-ng-#{pin}/packages/#{name}/#{v}/chksum", "sha256 #{name}-#{v}.tar.xz #{source_digest}\n"}
    end))

    repo = Path.join(tmp, "repo")
    File.mkdir!(repo)
    File.cd!(repo, fn ->
      Review.command!("git", ["init", "-q"])
      File.write!("mix.lock", lock)
      Review.command!("git", ["add", "mix.lock"])
      Review.command!("git", ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "fixture"])
      commit = Review.command!("git", ["rev-parse", "HEAD"]) |> String.trim()
      File.write!("mix.lock", "different checkout")

      fetch = fn actual, dest, _ -> assert actual == pin; File.cp!(ctng, dest) end
      download = fn _, dest -> File.cp!(component_fixture, dest) end
      opts = [fetch: fetch, download: download, cache: tmp, shared: nil]
      Toolchain.prepare(out, "repo", "tag", commit, opts)
      dest = Path.join(out, "toolchain-source-preparation")
      report = File.read!(Path.join(dest, "TOOLCHAIN-REVIEW.txt"))
      assert report =~ "Component archives: 4"
      assert report =~ "INCOMPLETE"
      assert File.read!(Path.join(dest, "ct-ng.config")) == config
      assert File.read!(Path.join(dest, "COMPONENTS.tsv")) =~ "gcc\t15.3.0"
      assert File.read!(Path.join(dest, "gcc-15.3.0.tar.xz")) == "component data"

      offline = Keyword.merge(opts, fetch: fn _, _, _ -> flunk("unexpected git fetch") end,
        download: fn _, _ -> flunk("unexpected download") end)
      Toolchain.prepare(out, "repo", "tag", commit, offline)
      assert File.read!(Path.join(dest, "TOOLCHAIN-REVIEW.txt")) == report

      File.write!(Path.join(dest, "gcc-15.3.0.tar.xz"), "corrupt")
      assert_raise RuntimeError, fn -> Toolchain.prepare(out, "repo", "tag", commit, offline) end
    end)
  end
end
