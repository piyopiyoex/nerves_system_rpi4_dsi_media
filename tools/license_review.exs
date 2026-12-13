# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

defmodule ReleaseLicenseReview do
  @moduledoc false
  @header ["PACKAGE", "VERSION", "LICENSE", "LICENSE FILES", "SOURCE ARCHIVE",
           "SOURCE SITE", "DEPENDENCIES WITH LICENSES"]
  @metadata ["README", "manifest.csv", "host-manifest.csv", "buildroot.config"]
  @limit 8 * 1024 * 1024

  def command!(program, args, opts \\ []) do
    case System.cmd(program, args, opts) do
      {output, 0} -> output
      {_, status} -> raise "#{program} failed (#{status}): #{inspect(args)}"
    end
  end

  # GNU tar に archive を走査させ、ファイル本体を BEAM のメモリに読み込まない。
  # 固定 locale・escape 表記。通常ファイルと hard link を区別する。
  def inventory(path, compressed \\ true) do
    mode = if compressed, do: "-tvzf", else: "-tvf"

    command!("tar", ["--numeric-owner", "--full-time", "--quoting-style=escape", mode, path],
      env: [{"LC_ALL", "C"}, {"TZ", "UTC"}])
    |> String.split("\n", trim: true)
    |> Enum.map(fn line ->
      case Regex.run(~r/^(\S)\S{9}\s+\S+\s+(\d+(?:,\s*\d+)?)\s+\d{4}-\d\d-\d\d\s+\d\d:\d\d:\d\d(?:\.\d+)?\s+(.*)$/, line) do
        [_, kind, size, raw] ->
          {name, hardlink} =
            case kind do
              "l" -> {raw |> String.split(" -> ", parts: 2) |> hd(), nil}
              "h" ->
                case String.split(raw, " link to ") do
                  [name, target] -> {name, String.replace_prefix(target, "./", "")}
                  _ -> {raw, nil}
                end

              _ -> {raw, nil}
            end

          %{name: String.replace_prefix(name, "./", ""), raw: name, regular: kind == "-",
            hardlink: hardlink, size: if(kind == "-", do: String.to_integer(size), else: 0)}

        _ ->
          raise "archive inventory の形式が不正です: #{inspect(line)}"
      end
    end)
  end

  # Buildroot は host / target の同一 source を hardlink-or-copy で保存する。
  # archive 内の一意な通常ファイルに解決できる hard link のみ収録済みとする。
  # tar の escape 表記や区切り文字が曖昧な path は推測で解決しない。
  def available_files(entries) do
    by_name = Enum.group_by(entries, & &1.name)

    by_name
    |> Map.keys()
    |> Enum.filter(&available?(&1, by_name, MapSet.new()))
    |> MapSet.new()
  end

  defp available?(name, entries, seen) do
    if MapSet.member?(seen, name) do
      false
    else
      case Map.get(entries, name) do
        [%{regular: true}] ->
          true

        [%{hardlink: target}] when is_binary(target) ->
          safe_link_path?(name) and safe_link_path?(target) and
            available?(target, entries, MapSet.put(seen, name))

        _ ->
          false
      end
    end
  end

  defp safe_link_path?(path) do
    Regex.match?(~r/\A[A-Za-z0-9._+@\/-]+\z/, path) and
      Enum.all?(String.split(path, "/"), &(&1 not in ["", ".", ".."]))
  end

  def member!(path, entries, name, compressed \\ true, limit \\ @limit) do
    case Enum.filter(entries, &(&1.name == name)) do
      [%{raw: raw, regular: true, size: size}] when size <= limit ->
        mode = if compressed, do: "-xOzf", else: "-xOf"
        command!("tar", ["--occurrence=1", mode, path, "--", raw])

      _ ->
        raise "metadata が不足、重複、または不正です: #{name}"
    end
  end

  # Buildroot の manifest は 1 package / 1 行。引用符内の comma と
  # escaped quote に対応し、複数行 field や壊れた CSV は拒否する。
  def csv_line(line), do: csv_fields(line, [])

  defp csv_fields(line, fields) do
    match =
      if String.starts_with?(line, "\"") do
        Regex.run(~r/\A"((?:[^"\r\n]|"")*)"(,|\z)/, line)
      else
        Regex.run(~r/\A([^",\r\n]*)(,|\z)/, line)
      end

    case match do
      [whole, value, separator] ->
        value = String.replace(value, "\"\"", "\"")
        fields = [value | fields]

        if separator == "," do
          rest = binary_part(line, byte_size(whole), byte_size(line) - byte_size(whole))
          csv_fields(rest, fields)
        else
          Enum.reverse(fields)
        end

      _ ->
        raise "manifest の CSV が不正です"
    end
  end

  def findings(text, regular, host \\ false) do
    rows = String.split(text, ~r/\r?\n/) |> Enum.reverse() |> Enum.drop_while(&(&1 == "")) |> Enum.reverse()

    case Enum.map(rows, &csv_line/1) do
      [@header | [_ | _] = records] ->
        Enum.flat_map(records, fn
          [package, version, license, license_files, source, site, _deps] when package != "" ->
            dir = package <> if(version == "", do: "", else: "-" <> version)
            sources = if host, do: "host-sources", else: "sources"
            licenses = if host, do: "host-licenses", else: "licenses"

            source_flags =
              cond do
                source in ["", "not saved"] -> ["source not recorded"]
                not MapSet.member?(regular, "#{sources}/#{dir}/#{source}") ->
                  ["source not found at expected path"]
                true -> []
              end

            license_flags =
              case String.split(license_files) do
                [] -> ["license files not specified"]
                files ->
                  for file <- files, not MapSet.member?(regular, "#{licenses}/#{dir}/#{file}"),
                    do: "license not found at expected path: #{file}"
              end

            flags = source_flags ++ license_flags ++
              if(license == "" or Regex.match?(~r/unknown|proprietary|nonfree|non-free/i, license),
                do: ["license requires manual review"], else: []) ++
              if(Regex.match?(~r/firmware|toolchain/i, package),
                do: ["redistribution / binary corresponding sources require manual review"], else: [])

            if flags == [], do: [], else: [{package, version, license, source, site, flags}]

          _ ->
            raise "manifest の行が不正です"
        end)

      _ ->
        raise "manifest の header または行が不正です"
    end
  end

  defp temp_dir!(parent, prefix, fun) do
    tmp = command!("mktemp", ["-d", Path.join(parent, prefix <> ".XXXXXX")]) |> String.trim_trailing("\n")

    try do
      fun.(tmp)
    after
      File.rm_rf!(tmp)
    end
  end

  defp write_reports!(out, reports) do
    temp_dir!(out, ".license", fn tmp ->
      for {name, text} <- reports, do: File.write!(Path.join(tmp, name), text)
      for {name, _} <- reports, do: File.rename!(Path.join(tmp, name), Path.join(out, name))
    end)
  end

  defp listing(entries) do
    entries |> Enum.map(& &1.name) |> Enum.uniq() |> Enum.sort() |> Enum.map_join("", &(&1 <> "\n"))
  end

  def review(out, portable, repo, tag, commit) do
    archive = Path.join(out, "buildroot-legal-info.tar.gz")
    entries = inventory(archive)
    metadata = Map.new(@metadata, &{&1, member!(archive, entries, &1)})
    regular = available_files(entries)
    portable_entries = inventory(Path.join(out, portable))

    warnings = metadata["README"] |> String.split("\n") |> Enum.filter(&String.starts_with?(&1, "WARNING:"))
    options = metadata["buildroot.config"] |> String.split("\n") |> Enum.filter(
      &Regex.match?(~r/^(# )?BR2_(PACKAGE_FFMPEG|STATIC_LIBS|SHARED_LIBS|SHARED_STATIC_LIBS)/, &1))

    candidates =
      Enum.flat_map([{"manifest.csv", false}, {"host-manifest.csv", true}], fn {title, host} ->
        ["[#{title}]" |
          Enum.flat_map(findings(metadata[title], regular, host), fn {pkg, ver, lic, src, site, flags} ->
            ["- #{pkg} #{ver}: #{lic}; source=#{src}; site=#{site}" | Enum.map(flags, &("  - " <> &1))]
          end)]
      end)

    lines = ["Repository: #{repo}", "Tag: #{tag}", "Commit: #{commit}",
      "Status: MANUAL REVIEW REQUIRED",
      "archive の収録確認であり、対応ソースの完全性・再配布許諾・法的適合性は未判定。",
      "", "=== Buildroot warnings ==="] ++
      if(warnings == [], do: ["明示的な WARNING 行なし（適合性を保証しない）"], else: warnings) ++
      ["", "=== Package review candidates ===",
       "manifest の通常の path 規則に基づく候補。例外や別配布先は人が確認する。"] ++ candidates ++
      ["", "=== Licensing-related Buildroot configuration ==="] ++
      if(options == [], do: ["該当設定なし（要確認）"], else: options) ++
      ["", "=== Manual checks ===",
       "- Buildroot 本体・Nerves の patch / build scripts・toolchain の対応ソース",
       "- firmware の実際の収録ファイルとライセンス条件（元 archive 全体も対象）",
       "- FFmpeg の実バイナリの buildconf / linkage、ライセンス表示と LGPL 条件",
       "- portable archive 内の filesystem image は未展開。内側の内容は別途確認する。",
       "- 追加 asset、対応ソース提供方法・実機結果・公開判断は手動確認。",
       "- コーデックの特許等は OSS ライセンスとは別に確認する。"]

    write_reports!(out, [
      {"legal-info-files.txt", listing(entries)},
      {"portable-files.txt", listing(portable_entries)},
      {"license-review.txt", Enum.join(lines, "\n") <> "\n"}
    ])

    IO.puts(Path.join(out, "license-review.txt"))
  end

  # lockfile は評価せず、既知の Hex entry だけを取り出す。
  def locked_packages(lock) do
    pattern = ~r/^\s*"([a-z0-9_]+)": \{:hex, :([a-z0-9_]+), "([0-9][0-9A-Za-z.+-]*)", .*"hexpm", "([0-9a-f]{64})"\},?\s*$/

    packages =
      lock |> String.split("\n") |> Enum.reduce(%{}, fn line, acc ->
        case Regex.run(pattern, line) do
          [_, key, package, version, digest] when key == package ->
            if package in ["nerves", "nerves_system_br"] or String.starts_with?(package, "nerves_toolchain_") do
              if Map.has_key?(acc, package), do: raise("重複した lock entry: #{package}")
              Map.put(acc, package, {version, digest})
            else
              acc
            end
          _ -> acc
        end
      end)

    toolchains = Enum.count(packages, fn {p, _} -> String.starts_with?(p, "nerves_toolchain_") end)

    unless Map.has_key?(packages, "nerves") and Map.has_key?(packages, "nerves_system_br") and toolchains == 1 do
      raise "タグの Nerves / Buildroot / toolchain の lock entry を確認できません"
    end

    packages
  end

  def digest!(path) do
    <<digest::binary-size(64), " ", _::binary>> = command!("sha256sum", ["--zero", "--", path])
    digest
  end

  def verify_digest!(path, expected) do
    unless digest!(path) == expected, do: raise("Hex lock checksum 不一致: #{path}")
  end

  def download_hex(package, version, digest, destination) do
    url = "https://repo.hex.pm/tarballs/#{package}-#{version}.tar"
    command!("curl", ["--fail", "--silent", "--show-error", "--location", "--proto", "=https",
      "--proto-redir", "=https", "--connect-timeout", "30", "--max-time", "600", "--output", destination, url])
    verify_digest!(destination, digest)
    url
  end

  def buildroot_version(package) do
    temp_dir!(Path.dirname(package), ".hex-contents", fn tmp ->
      contents = Path.join(tmp, "contents.tar.gz")
      File.write!(contents, member!(package, inventory(package, false), "contents.tar.gz", false, 64 * 1024 * 1024))
      script = member!(contents, inventory(contents), "create-build.sh")

      case Regex.scan(~r/^NERVES_BR_VERSION=([0-9A-Za-z.-]+)$/m, script) do
        [[_, version]] -> version
        _ -> raise "Buildroot version を確認できません"
      end
    end)
  end

  defp ensure_absent!(path) do
    case File.lstat(path) do
      {:error, :enoent} -> :ok
      _ -> raise "既存の準備資料は上書きしません: #{path}"
    end
  end

  def prepare(out, repo, tag, commit, download \\ &download_hex/4) do
    lock = command!("git", ["show", "#{commit}:mix.lock"])
    packages = locked_packages(lock)
    dest = Path.join(out, "source-preparation")
    ensure_absent!(dest)

    temp_dir!(out, ".source", fn tmp ->
      staging = Path.join(tmp, "source-preparation")
      File.mkdir!(staging)
      source = Path.join(staging, "system-source.tar.gz")
      command!("git", ["archive", "--format=tar.gz", "--output=#{source}", "--prefix=#{tag}/", commit])
      File.write!(Path.join(staging, "mix.lock"), lock)

      collected =
        packages |> Enum.sort() |> Enum.map(fn {pkg, {ver, digest}} ->
          filename = "#{pkg}-#{ver}.tar"
          path = Path.join(staging, filename)
          url = download.(pkg, ver, digest, path)
          verify_digest!(path, digest)
          "- #{filename}: #{url} (Hex lock SHA-256 verified)"
        end)

      {br, _} = Map.fetch!(packages, "nerves_system_br")
      br_ver = buildroot_version(Path.join(staging, "nerves_system_br-#{br}.tar"))
      {tc, {tc_ver, _}} = Enum.find(packages, fn {p, _} -> String.starts_with?(p, "nerves_toolchain_") end)

      lines = ["Repository: #{repo}", "Tag: #{tag}", "Commit: #{commit}",
        "Status: INCOMPLETE - MANUAL REVIEW REQUIRED", "配布用の承認済み archive ではない。", "",
        "=== Collected source inputs ===", "- system-source.tar.gz: git archive #{commit}"] ++ collected ++
        ["", "=== Still to obtain / verify ===",
         "- Buildroot #{br_ver}: https://buildroot.org/downloads/ (exact source archive and patches)",
         "- #{tc} #{tc_ver}: https://github.com/nerves-project/toolchains/tree/v#{tc_ver}",
         "  Hex toolchain package は wrapper。コンパイラ等の対応ソース、Crosstool-NG、patch、設定は別途取得・確認。",
         "- firmware archive 全体と portable 内の個別ファイルの再配布条件。",
         "- 全対象の license notice、ソース・設定・patch の対応関係と配布方法。"]

      File.write!(Path.join(staging, "SOURCE-REVIEW.txt"), Enum.join(lines, "\n") <> "\n")
      sums = File.ls!(staging) |> Enum.sort() |> Enum.map_join("", fn name ->
        "#{digest!(Path.join(staging, name))}  #{name}\n"
      end)
      File.write!(Path.join(staging, "SHA256SUMS"), sums)
      ensure_absent!(dest)
      command!("mv", ["-T", "--no-clobber", "--", staging, dest])
      if File.exists?(staging), do: raise("既存の準備資料は上書きしません: #{dest}")
    end)

    IO.puts(Path.join(dest, "SOURCE-REVIEW.txt"))
  end

  defp regular_file!(path) do
    case File.lstat(path) do
      {:ok, %{type: :regular}} -> path
      _ -> raise "通常ファイルが必要です: #{path}"
    end
  end

  defp directory!(path) do
    case File.lstat(path) do
      {:ok, %{type: :directory}} -> path
      _ -> raise "通常ディレクトリが必要です: #{path}"
    end
  end

  defp checksums(dir, names) do
    names |> Enum.sort() |> Enum.map_join("", fn name ->
      "#{digest!(regular_file!(Path.join(dir, name)))}  #{name}\n"
    end)
  end

  defp verify_directory!(dir, names) do
    directory!(dir)
    unless Enum.sort(File.ls!(dir)) == Enum.sort(["SHA256SUMS" | names]) do
      raise "準備資料のファイル構成が不正です: #{dir}"
    end

    unless File.read!(regular_file!(Path.join(dir, "SHA256SUMS"))) == checksums(dir, names) do
      raise "準備資料の SHA-256 不一致: #{dir}"
    end
  end

  defp publish_directory!(staging, dest) do
    ensure_absent!(dest)
    command!("mv", ["-T", "--no-clobber", "--", staging, dest])
    if File.exists?(staging), do: raise("既存の準備資料は上書きしません: #{dest}")
  end

  defp prepare_inputs!(out, repo, tag, commit, download) do
    dest = Path.join(out, "source-preparation")
    lock = command!("git", ["show", "#{commit}:mix.lock"])
    packages = locked_packages(lock)

    case File.lstat(dest) do
      {:error, :enoent} -> prepare(out, repo, tag, commit, download)
      {:ok, %{type: :directory}} -> :ok
      _ -> raise "既存の準備資料が不正です: #{dest}"
    end

    names = ["system-source.tar.gz", "mix.lock", "SOURCE-REVIEW.txt"] ++
      Enum.map(packages, fn {pkg, {ver, _}} -> "#{pkg}-#{ver}.tar" end)
    verify_directory!(dest, names)

    unless File.read!(Path.join(dest, "mix.lock")) == lock do
      raise "準備済み mix.lock と release commit が一致しません"
    end

    report = File.read!(Path.join(dest, "SOURCE-REVIEW.txt"))
    unless String.starts_with?(report, "Repository: #{repo}\nTag: #{tag}\nCommit: #{commit}\n") do
      raise "準備済み source report の対象が一致しません"
    end

    for {pkg, {ver, digest}} <- packages do
      verify_digest!(Path.join(dest, "#{pkg}-#{ver}.tar"), digest)
    end

    IO.puts("既存の source-preparation を検証: #{dest}")
    {ver, digest} = Map.fetch!(packages, "nerves_system_br")
    {Path.join(dest, "nerves_system_br-#{ver}.tar"), digest}
  end

  defp buildroot_inputs!(package, out) do
    version = buildroot_version(package)

    unless Regex.match?(~r/\A20[0-9]{2}\.[0-9]{2}(?:\.[0-9]+)?\z/, version) do
      raise "公式 release archive に対応していない Buildroot version: #{version}"
    end

    files = temp_dir!(out, ".br-inputs", fn tmp ->
      inner = Path.join(tmp, "contents.tar.gz")
      File.write!(inner, member!(package, inventory(package, false), "contents.tar.gz", false, 64 * 1024 * 1024))
      entries = inventory(inner)
      regular = available_files(entries)

      for name <- ["create-build.sh", "scripts/download-buildroot.sh", "scripts/buildroot-state.sh"] do
        unless MapSet.member?(regular, name), do: raise("Nerves System BR の script が不足: #{name}")
      end

      patches = regular |> Enum.filter(&(String.starts_with?(&1, "patches/buildroot/") and String.ends_with?(&1, ".patch")))
      if patches == [], do: raise("Nerves System BR の Buildroot patch が不足")

      regular |> Enum.filter(&Regex.match?(~r/\A(?:patches\/|scripts\/|LICENSES\/)|\A(?:create-build\.sh|nerves\.mk|external\.mk|Config\.in)\z/, &1))
      |> Enum.sort() |> Enum.map_join("", &(&1 <> "\n"))
    end)

    legal = Path.join(out, "buildroot-legal-info.tar.gz")
    config = member!(legal, inventory(legal), "buildroot.config")
    if String.trim(config) == "", do: raise("buildroot.config が空です")
    {version, files, config}
  end

  def download_buildroot(url, dest) do
    command!("curl", ["--fail", "--silent", "--show-error", "--location", "--proto", "=https",
      "--proto-redir", "=https", "--connect-timeout", "30", "--max-time", "600", "--output", dest, url])
  end

  defp trusted_digest!(nil), do: nil
  defp trusted_digest!(digest) do
    unless Regex.match?(~r/\A[0-9a-fA-F]{64}\z/, digest), do: raise("NERVES_BUILDROOT_SHA256 の形式が不正です")
    String.downcase(digest)
  end

  defp verify_buildroot_digest!(path, expected) do
    if expected && digest!(path) != expected, do: raise("Buildroot の信頼済み SHA-256 不一致: #{path}")
  end

  defp compare_build_cache!(path, cache) do
    cached = Path.join(cache, Path.basename(path))

    case File.stat(cached) do
      {:error, :enoent} -> "not available"
      {:ok, %{type: :regular}} ->
        unless digest!(cached) == digest!(path), do: raise("Buildroot の cache と取得 archive が一致しません: #{cached}")
        "matched local build cache"
      _ -> raise "Buildroot cache を確認できません: #{cached}"
    end
  end

  defp verify_buildroot_files!(dir, filename, version, files, config, expected, cache) do
    archive = Path.join(dir, filename)
    verify_buildroot_digest!(archive, expected)
    cache_result = compare_build_cache!(archive, cache)
    license = member!(archive, inventory(archive), "buildroot-#{version}/COPYING")
    if String.trim(license) == "", do: raise("Buildroot COPYING が空です")

    unless File.read!(regular_file!(Path.join(dir, "COPYING"))) == license and
           File.read!(regular_file!(Path.join(dir, "buildroot.config"))) == config and
           File.read!(regular_file!(Path.join(dir, "NERVES-BR-FILES.txt"))) == files do
      raise "Buildroot 準備資料と元 archive / 設定が一致しません"
    end

    if File.stat!(regular_file!(Path.join(dir, filename <> ".sign"))).size == 0 do
      raise "Buildroot の detached signature が空です"
    end

    cache_result
  end

  def prepare_all(out, repo, tag, commit, opts \\ []) do
    expected = trusted_digest!(Keyword.get(opts, :trusted_digest, System.get_env("NERVES_BUILDROOT_SHA256")))
    cache = Keyword.get(opts, :cache, System.get_env("NERVES_BR_DL_DIR") || Path.join(System.user_home!(), ".nerves/dl"))
    download = Keyword.get(opts, :download, &download_buildroot/2)
    hex_download = Keyword.get(opts, :hex_download, &download_hex/4)
    {package, package_digest} = prepare_inputs!(out, repo, tag, commit, hex_download)
    {version, files, config} = buildroot_inputs!(package, out)
    filename = "buildroot-#{version}.tar.gz"
    url = "https://buildroot.org/downloads/#{filename}"
    dest = Path.join(out, "buildroot-source-preparation")
    names = [filename, filename <> ".sign", "COPYING", "buildroot.config", "NERVES-BR-FILES.txt", "BUILDROOT-REVIEW.txt"]
    identity = "Repository: #{repo}\nTag: #{tag}\nCommit: #{commit}\nBuildroot: #{version}\nNerves System BR SHA-256: #{package_digest}\n"

    case File.lstat(dest) do
      {:error, :enoent} ->
        temp_dir!(out, ".buildroot", fn tmp ->
          staging = Path.join(tmp, "buildroot-source-preparation")
          File.mkdir!(staging)
          archive = Path.join(staging, filename)
          download.(url, archive)
          regular_file!(archive)
          verify_buildroot_digest!(archive, expected)
          download.(url <> ".sign", Path.join(staging, filename <> ".sign"))
          File.write!(Path.join(staging, "COPYING"), member!(archive, inventory(archive), "buildroot-#{version}/COPYING"))
          File.write!(Path.join(staging, "buildroot.config"), config)
          File.write!(Path.join(staging, "NERVES-BR-FILES.txt"), files)
          cache_result = verify_buildroot_files!(staging, filename, version, files, config, expected, cache)
          auth = if expected, do: "matched maintainer-supplied trusted SHA-256", else: "UNVERIFIED - detached signature requires trusted key verification"

          lines = [
            "Status: INCOMPLETE - MANUAL REVIEW REQUIRED",
            "Source: #{url}",
            "Signature: #{url}.sign",
            "Archive SHA-256: #{digest!(archive)}",
            "Upstream authentication: #{auth}",
            "Build cache comparison: #{cache_result}",
            "Nerves patches / scripts: ../source-preparation/#{Path.basename(package)} (Hex lock verified)",
            "NERVES-BR-FILES.txt は上記 package 内の確認対象一覧。patch は未適用。",
            "buildroot.config は検証済み legal-info archive から取得。",
            "SHA256SUMS はローカル整合性の記録。信頼済み digest や署名検証の代わりにはならない。",
            "toolchain、localedef、firmware、実際の対応関係と公開判断は別途確認。"
          ]

          File.write!(Path.join(staging, "BUILDROOT-REVIEW.txt"), identity <> Enum.join(lines, "\n") <> "\n")
          File.write!(Path.join(staging, "SHA256SUMS"), checksums(staging, names))
          publish_directory!(staging, dest)
        end)

      {:ok, %{type: :directory}} ->
        verify_directory!(dest, names)
        unless String.starts_with?(File.read!(Path.join(dest, "BUILDROOT-REVIEW.txt")), identity) do
          raise "既存の Buildroot report の対象が一致しません"
        end
        verify_buildroot_files!(dest, filename, version, files, config, expected, cache)
        IO.puts("既存の buildroot-source-preparation を検証: #{dest}")

      _ -> raise "既存の Buildroot 準備資料が不正です: #{dest}"
    end

    IO.puts(Path.join(dest, "BUILDROOT-REVIEW.txt"))
    if expected, do: IO.puts("Buildroot: trusted SHA-256 matched"),
      else: IO.puts("Buildroot: upstream signature verification still required (unless separately verified)")
  end

  def main(args) do
    case args do
      ["review", out, portable, repo, tag, commit] -> review(out, portable, repo, tag, commit)
      ["prepare", out, _portable, repo, tag, commit] -> prepare_all(out, repo, tag, commit)
      _ -> raise "usage: license_review.exs {review|prepare} out portable repo tag commit"
    end
  end
end
