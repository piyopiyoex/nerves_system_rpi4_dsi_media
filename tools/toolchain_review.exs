# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

defmodule ReleaseToolchainReview do
  @moduledoc false
  alias ReleaseLicenseReview, as: Review

  # URL の展開に必要な既知の package 名だけを扱う。版と digest は固定値にしない。
  @labels %{
    "GCC" => "gcc", "binutils" => "binutils", "Linux headers" => "linux",
    "glibc" => "glibc", "GDB" => "gdb", "expat" => "expat",
    "gettext" => "gettext", "GMP" => "gmp", "ISL" => "isl",
    "libiconv" => "libiconv", "MPC" => "mpc", "MPFR" => "mpfr",
    "ncurses" => "ncurses", "zlib" => "zlib", "musl" => "musl",
    "bison" => "bison", "m4" => "m4"
  }

  def components(readme, config) do
    rows = Regex.scan(~r/^\| ([^|]+?) \| ([0-9][0-9A-Za-z.+-]*) \| \x60([^\x60]+)\x60 \|$/m,
      readme, capture: :all_but_first)

    versions = Regex.scan(~r/^(CT_[A-Z0-9_]+_VERSION)="([^"]+)"$/m, config,
      capture: :all_but_first)

    if rows == [] or length(versions) != map_size(Map.new(versions, &List.to_tuple/1)) do
      raise "toolchain component metadata が不足または重複しています"
    end

    actual = Map.new(versions, &List.to_tuple/1)
    result = Enum.map(rows, fn [label, version, license] ->
      pkg = Map.fetch!(@labels, label)
      key = "CT_#{String.upcase(pkg)}_VERSION"
      unless Map.get(actual, key) == version, do: raise("toolchain 実設定と版が不一致: #{key}")
      {pkg, version, license}
    end)

    names = Enum.map(result, &elem(&1, 0))
    unless length(names) == length(Enum.uniq(names)) and
           Enum.all?(["gcc", "binutils", "linux"], &(&1 in names)) and
           Enum.any?(["glibc", "musl"], &(&1 in names)) do
      raise "toolchain component 一覧が不足または重複しています"
    end

    # 上流の version metadata にない CT_*_VERSION は推測で除外しない。
    known = Enum.map(names, &("CT_#{String.upcase(&1)}_VERSION"))
    extra = Map.keys(actual) -- (known ++ ["CT_CONFIG_VERSION", "CT_TOOLCHAIN_PKGVERSION"])
    {Enum.sort(result), Enum.sort(extra)}
  end

  def source_spec(pkg, version, license, checksum) do
    candidates = for ext <- [".tar.xz", ".tar.gz", ".tar.bz2"], do: "#{pkg}-#{version}#{ext}"
    rows = Regex.scan(~r/^sha256 ([A-Za-z0-9._+-]+) ([0-9a-f]{64})$/m,
      checksum, capture: :all_but_first)
    {filename, digest} =
      Enum.find_value(candidates, fn name ->
        case Enum.filter(rows, fn [file, _] -> file == name end) do
          [[_, hash]] -> {name, hash}
          [] -> nil
          _ -> raise "Crosstool-NG checksum が重複: #{name}"
        end
      end) || raise("対応する SHA-256 がありません: #{pkg} #{version}")

    base =
      case pkg do
        "gcc" -> "https://ftp.gnu.org/gnu/gcc/gcc-#{version}"
        "linux" -> "https://cdn.kernel.org/pub/linux/kernel/v#{hd(String.split(version, "."))}.x"
        "expat" -> "https://github.com/libexpat/libexpat/releases/download/R_#{String.replace(version, ".", "_")}"
        "isl" -> "https://libisl.sourceforge.io"
        "zlib" -> "https://github.com/madler/zlib/releases/download/v#{version}"
        "musl" -> "https://musl.libc.org/releases"
        pkg when pkg in ["binutils", "glibc", "gdb", "gettext", "gmp", "libiconv",
                         "mpc", "mpfr", "ncurses", "bison", "m4"] -> "https://ftp.gnu.org/gnu/#{pkg}"
      end

    %{pkg: pkg, version: version, license: license, file: filename, sha: digest, url: "#{base}/#{filename}"}
  end

  defp wrapper_inputs!(out, commit, tmp) do
    packages = Review.locked_packages(Review.command!("git", ["show", "#{commit}:mix.lock"]))
    {pkg, {version, digest}} = Enum.find(packages, fn {name, _} -> String.starts_with?(name, "nerves_toolchain_") end)
    wrapper = Path.join([out, "source-preparation", "#{pkg}-#{version}.tar"])
    Review.verify_digest!(Review.regular_file!(wrapper), digest)
    inner = Path.join(tmp, "wrapper.tar.gz")
    File.write!(inner, Review.member!(wrapper, Review.inventory(wrapper, false), "contents.tar.gz", false, 64 * 1024 * 1024))
    entries = Review.inventory(inner)
    script = Review.member!(inner, entries, "build.sh")
    pin = case Regex.scan(~r/^CTNG_TAG="([0-9a-f]{40})"$/m, script) do
      [[_, hash]] -> hash
      _ -> raise "固定 Crosstool-NG commit を確認できません"
    end

    {pkg, version, digest, pin, Review.member!(inner, entries, "README.md")}
  end

  # 元の legal-info archive に含まれる binary toolchain を一時ファイルに stream する。
  # tar 内の path を filesystem に展開せず、toolchain の実設定だけを読む。
  defp binary_config!(out, pkg, version, tmp) do
    legal = Path.join(out, "buildroot-legal-info.tar.gz")
    entries = Review.inventory(legal)
    manifest = Review.member!(legal, entries, "manifest.csv")
    rows = manifest |> String.split("\n", trim: true) |> Enum.map(&Review.csv_line/1)
    file = case Enum.filter(rows, &(hd(&1) == "toolchain-external-custom")) do
      [[_, _, _, _, filename, _, _]] -> filename
      _ -> raise "toolchain manifest の行が不足または重複しています"
    end

    unless Regex.match?(~r/\A[A-Za-z0-9._+-]+\.tar\.xz\z/, file) and
           String.starts_with?(file, pkg <> "-") and String.contains?(file, "-#{version}-") do
      raise "toolchain archive 名と lock が一致しません"
    end

    name = "sources/toolchain-external-custom/#{file}"
    binary = Path.join(tmp, "toolchain.tar.xz")

    case Enum.filter(entries, &(&1.name == name)) do
      [%{regular: true, raw: raw, size: size}] when size > 0 ->
        Review.command!("bash", ["-c", ~S(tar --occurrence=1 -xOzf "$1" -- "$2" > "$3"), "extract", legal, raw, binary])
        unless File.stat!(binary).size == size, do: raise("toolchain archive size 不一致")
      _ -> raise "toolchain binary archive が不足または通常ファイルではありません: #{name}"
    end

    nested = Review.inventory(binary, false)
    config = Review.member!(binary, nested, "#{pkg}/ct-ng.config", false)
    defconfig = Review.member!(binary, nested, "#{pkg}/ct-ng.defconfig", false)
    tag = Review.member!(binary, nested, "#{pkg}/nerves-toolchain.tag", false) |> String.trim()
    unless tag == version, do: raise("toolchain binary version 不一致")
    {file, Review.digest!(binary), config, defconfig}
  end

  def fetch_ctng(pin, dest, tmp) do
    checkout = Path.join(tmp, "ctng-git")
    File.mkdir!(checkout)
    Review.command!("git", ["init", "-q", checkout])
    Review.command!("git", ["-C", checkout, "fetch", "--depth=1", "--no-tags",
      "https://github.com/crosstool-ng/crosstool-ng.git", pin])
    actual = Review.command!("git", ["-C", checkout, "rev-parse", "FETCH_HEAD"]) |> String.trim()
    unless actual == pin, do: raise("Crosstool-NG commit 不一致")
    Review.command!("git", ["-C", checkout, "archive", "--format=tar.gz",
      "--prefix=crosstool-ng-#{pin}/", "--output=#{dest}", pin])
  end

  defp specs!(ctng, pin, components) do
    entries = Review.inventory(ctng)
    Enum.map(components, fn {pkg, version, license} ->
      path = "crosstool-ng-#{pin}/packages/#{pkg}/#{version}/chksum"
      source_spec(pkg, version, license, Review.member!(ctng, entries, path))
    end)
  end

  defp verify_source!(path, spec) do
    unless Review.digest!(Review.regular_file!(path)) == spec.sha do
      raise "Crosstool-NG SHA-256 不一致: #{spec.file}"
    end
  end

  def collect_source!(spec, dest, caches, download) do
    cached = Enum.find(caches, fn root ->
      case File.lstat(Path.join(root, spec.file)) do
        {:error, :enoent} -> false
        {:ok, %{type: :regular}} -> true
        _ -> raise "cache の source archive が不正: #{root}/#{spec.file}"
      end
    end)

    if cached do
      path = Path.join(cached, spec.file)
      verify_source!(path, spec)
      File.cp!(path, dest)
      IO.puts("source cache を再利用: #{spec.file}")
    else
      download.(spec.url, dest)
    end

    verify_source!(dest, spec)
  end

  defp inventory_text(specs) do
    Enum.map_join(specs, "", fn s -> "#{s.pkg}\t#{s.version}\t#{s.license}\t#{s.file}\t#{s.sha}\t#{s.url}\n" end)
  end

  def prepare(out, repo, tag, commit, opts \\ []) do
    out = Path.expand(out)
    dest = Path.join(out, "toolchain-source-preparation")
    download = Keyword.get(opts, :download, &Review.download_buildroot/2)
    fetch = Keyword.get(opts, :fetch, &fetch_ctng/3)
    cache = Keyword.get(opts, :cache, System.get_env("NERVES_BR_DL_DIR") || Path.join(System.user_home!(), ".nerves/dl"))
    shared = Keyword.get(opts, :shared, System.get_env("NERVES_TOOLCHAIN_SOURCE_CACHE"))

    Review.temp_dir!(out, ".toolchain", fn tmp ->
      {pkg, version, digest, pin, readme} = wrapper_inputs!(out, commit, tmp)
      {binary, binary_digest, config, defconfig} = binary_config!(out, pkg, version, tmp)
      {components, extra} = components(readme, config)
      ctng_name = "crosstool-ng-#{pin}.tar.gz"
      identity = "Repository: #{repo}\nTag: #{tag}\nCommit: #{commit}\nToolchain: #{pkg} #{version}\nWrapper SHA-256: #{digest}\nBinary: #{binary}\nBinary SHA-256: #{binary_digest}\nCrosstool-NG: #{pin}\n"
      fixed = [ctng_name, "ct-ng.config", "ct-ng.defconfig", "TOOLCHAIN-README.md", "COMPONENTS.tsv", "TOOLCHAIN-REVIEW.txt"]

      case File.lstat(dest) do
        {:error, :enoent} ->
          staging = Path.join(tmp, "toolchain-source-preparation")
          File.mkdir!(staging)
          ctng = Path.join(staging, ctng_name)
          fetch.(pin, ctng, tmp)
          specs = specs!(ctng, pin, components)

          for spec <- specs do
            caches = Enum.reject([shared, Path.join(cache, spec.pkg), cache], &is_nil/1)
            collect_source!(spec, Path.join(staging, spec.file), caches, download)
          end

          File.write!(Path.join(staging, "ct-ng.config"), config)
          File.write!(Path.join(staging, "ct-ng.defconfig"), defconfig)
          File.write!(Path.join(staging, "TOOLCHAIN-README.md"), readme)
          File.write!(Path.join(staging, "COMPONENTS.tsv"), inventory_text(specs))
          report = [
            "Status: INCOMPLETE - MANUAL REVIEW REQUIRED",
            "Crosstool-NG source: https://github.com/crosstool-ng/crosstool-ng/tree/#{pin}",
            "Component archives: #{length(specs)} (SHA-256 matched pinned Crosstool-NG metadata)",
            "Additional CT version keys: #{Enum.join(extra, ", ")}",
            "Nerves build script / patches / defaults: ../source-preparation/#{pkg}-#{version}.tar (Hex lock verified)",
            "実 binary archive の ct-ng.config / ct-ng.defconfig を保存。",
            "既知の HTTPS URL と固定 Crosstool-NG checksum を使用。ct-ng の実行や compiler の再構築は行わない。",
            "Crosstool-NG の全 patch / 各 source 内の license notice を保持。実際の patch 適用・追加依存・再配布条件と完全な対応関係は手動確認。",
            "元の compiler archive は legal-info に保持。収集資料は公開承認ではない。"
          ]
          File.write!(Path.join(staging, "TOOLCHAIN-REVIEW.txt"), identity <> Enum.join(report, "\n") <> "\n")
          names = fixed ++ Enum.map(specs, & &1.file)
          File.write!(Path.join(staging, "SHA256SUMS"), Review.checksums(staging, names))
          Review.publish_directory!(staging, dest)

        {:ok, %{type: :directory}} ->
          ctng = Review.regular_file!(Path.join(dest, ctng_name))
          specs = specs!(ctng, pin, components)
          Review.verify_directory!(dest, fixed ++ Enum.map(specs, & &1.file))
          unless String.starts_with?(File.read!(Path.join(dest, "TOOLCHAIN-REVIEW.txt")), identity) and
                 File.read!(Path.join(dest, "ct-ng.config")) == config and
                 File.read!(Path.join(dest, "ct-ng.defconfig")) == defconfig and
                 File.read!(Path.join(dest, "TOOLCHAIN-README.md")) == readme and
                 File.read!(Path.join(dest, "COMPONENTS.tsv")) == inventory_text(specs) do
            raise "既存 toolchain 資料と元 release が不一致"
          end
          for spec <- specs, do: verify_source!(Path.join(dest, spec.file), spec)
          IO.puts("既存の toolchain-source-preparation を検証: #{dest}")

        _ -> raise "既存 toolchain 資料が不正です: #{dest}"
      end
    end)

    IO.puts(Path.join(dest, "TOOLCHAIN-REVIEW.txt"))
  end
end
