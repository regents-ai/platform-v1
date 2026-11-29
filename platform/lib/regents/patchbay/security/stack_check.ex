defmodule Regents.Patchbay.Security.StackCheck do
  @moduledoc """
  Sub-millisecond, version-accurate dependency security checker for Patchbay.

  Parses exact pinned versions from 12+ manifest, lockfile, and SBOM formats
  (`package.json`, `package-lock.json`, `pnpm-lock.yaml`, `yarn.lock` v1/Berry,
  `composer.json`, `composer.lock`, `mix.lock`, `Cargo.toml`, `Cargo.lock`,
  `requirements.txt`, `uv.lock`, `poetry.lock`, `go.mod`, `go.sum`,
  `Gemfile.lock`, CycloneDX JSON SBOM, SPDX JSON SBOM, or `name@version` lists)
  up to 2 MB / 1,500 packages, canonicalizes ecosystem aliases (including PyPI
  PEP 503 `_`/`-`/`.` equivalence), and evaluates pins in $O(P)$ time against
  the ETS inverted index (`Regents.Patchbay.Security.CveIndex`) using SemVer
  2.0.0 ordering and OSV `introduced` / `fixed` / `last_affected` ranges.
  """

  alias Regents.Patchbay.Forum.PostAddress
  alias Regents.Patchbay.Incidents
  alias Regents.Patchbay.Security.CveIndex

  @max_input_bytes 2 * 1024 * 1024
  @max_packages 1_500
  @max_plain_lines 10_000
  @max_plain_line_bytes 256

  @purl_ecosystems %{
    "npm" => "npm",
    "pypi" => "pypi",
    "composer" => "packagist",
    "packagist" => "packagist",
    "cargo" => "cargo",
    "golang" => "go",
    "go" => "go",
    "hex" => "hex",
    "gem" => "rubygems",
    "rubygems" => "rubygems",
    "maven" => "maven",
    "nuget" => "nuget",
    "deb" => "debian",
    "apk" => "alpine"
  }

  @scoped_at_re ~r/\A(@[^@\s\/]+\/[^@\s=<>!~]+)@([^\s,;]+)\z/
  @pkg_at_re ~r/\A([^@\s=<>!~]+)@([^\s,;]+)\z/
  @req_spec_re ~r/\A([a-zA-Z0-9._\/@-]+)(?:\[[^\]]+\])?\s*(?:===|==|~=|>=|<=|=)\s*([^\s,;]+)/
  @space_ver_re ~r/\A([a-zA-Z0-9._\/@-]+)\s+(v?[0-9][^\s,;]*)\z/
  @clean_ver_re ~r/\A[0-9]+(?:\.[0-9]+)*(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?\z/
  @pnpm_line_re ~r/^\s{2,4}['"]?\/?((?:@[^@\/\s'"]+\/)?[^@\/\s'":(]+)[@\/]([0-9][^'":(\s]*)[^:]*:\s*$/

  @type parsed_package :: %{
          ecosystem: String.t() | nil,
          name: String.t(),
          version: String.t() | nil
        }

  @doc "Parse raw manifest/lockfile/SBOM text or package list and evaluate against the ETS CVE index."
  @spec check(String.t() | [map()]) :: {:ok, map()} | {:error, String.t()}
  def check(input) when is_binary(input) do
    if byte_size(input) > @max_input_bytes do
      {:error, "Manifest text exceeds 2 MB limit."}
    else
      case parse_manifest(input) do
        [] ->
          {:error,
           "No package names detected. Paste or upload package.json, package-lock.json, pnpm-lock.yaml, yarn.lock, composer.lock, mix.lock, requirements.txt, uv.lock, poetry.lock, Cargo.toml, Cargo.lock, go.mod, go.sum, Gemfile.lock, CycloneDX/SPDX JSON SBOM, or a comma/line-separated list of packages."}

        packages ->
          {:ok, evaluate_index(packages, CveIndex.fetch(), Incidents.all())}
      end
    end
  end

  def check(packages) when is_list(packages) do
    normalized =
      packages
      |> Enum.flat_map(&normalize_package_entry/1)
      |> dedupe_packages()
      |> Enum.take(@max_packages)

    if normalized == [] do
      {:error, "Provide at least one package name to check."}
    else
      {:ok, evaluate_index(normalized, CveIndex.fetch(), Incidents.all())}
    end
  end

  def check(_other), do: {:error, "Provide manifest text or a list of packages."}

  @doc """
  Pure evaluator: match parsed packages against a list of CVE posts (or a
  pre-built `CveIndex.index()`) and curated briefings.
  """
  @spec evaluate([parsed_package()], [map()] | CveIndex.index(), [map()]) :: map()
  def evaluate(packages, cves_or_index, briefings \\ [])

  def evaluate(packages, %{by_name: _} = index, briefings) when is_list(packages) do
    evaluate_index(packages, index, briefings)
  end

  def evaluate(packages, cves, briefings) when is_list(packages) and is_list(cves) do
    evaluate_index(packages, CveIndex.build_index(cves), briefings)
  end

  defp evaluate_index(packages, index, briefings) do
    {cve_matches, cleared} = match_index(index, packages)
    briefing_matches = match_briefings(briefings, packages)

    matches =
      (cve_matches ++ briefing_matches)
      |> Enum.sort_by(&{not &1.exploited, -(&1.score || 0.0)})

    cleared = Enum.uniq_by(cleared, &{&1.cve_id, &1.package, &1.installed_version})

    %{
      checked_packages: packages,
      package_count: length(packages),
      versioned_package_count: Enum.count(packages, &(not is_nil(&1.version))),
      cves_scanned: index.count,
      match_count: length(matches),
      kev_match_count: Enum.count(matches, & &1.exploited),
      unfixed_match_count: Enum.count(matches, &(not &1.fix_available)),
      cleared_count: length(cleared),
      cleared_packages: cleared,
      matches: matches
    }
  end

  @doc "Extract normalized `{ecosystem, name, version}` entries from common manifest, lockfile, and SBOM formats."
  @spec parse_manifest(String.t()) :: [parsed_package()]
  def parse_manifest(text) when is_binary(text) do
    text
    |> String.trim()
    |> dispatch_manifest_parser()
    |> dedupe_packages()
    |> Enum.take(@max_packages)
  end

  defp dispatch_manifest_parser(""), do: []

  defp dispatch_manifest_parser(trimmed) do
    parsers = [
      {&String.starts_with?(&1, "{"), &parse_json_manifest/1},
      {&String.contains?(&1, "{:hex,"), &parse_mix_lock/1},
      {&String.contains?(&1, "[[package]]"), &parse_toml_lock/1},
      {&pnpm_lock?/1, &parse_pnpm_lock/1},
      {&yarn_lock?/1, &parse_yarn_lock/1},
      {&gemfile_lock?/1, &parse_gemfile_lock/1},
      {&String.contains?(&1, "[dependencies]"), &parse_cargo_toml/1},
      {&go_mod?/1, &parse_go_mod/1},
      {&go_sum?/1, &parse_go_sum/1}
    ]

    case Enum.find(parsers, fn {match?, _parser} -> match?.(trimmed) end) do
      {_match?, parser} -> parser.(trimmed)
      nil -> parse_plain_or_requirements(trimmed)
    end
  end

  defp pnpm_lock?(text),
    do:
      String.contains?(text, "lockfileVersion:") and
        (String.contains?(text, "\npackages:") or String.contains?(text, "\nsnapshots:"))

  defp yarn_lock?(text),
    do:
      String.contains?(text, "yarn lockfile v1") or
        (String.contains?(text, "__metadata:") and String.contains?(text, "resolution:"))

  defp gemfile_lock?(text),
    do: String.contains?(text, "GEM\n") and String.contains?(text, "specs:\n")

  defp go_mod?(text),
    do: String.contains?(text, "module ") and String.contains?(text, "require")

  defp go_sum?(text),
    do: Regex.match?(~r/^\S+\s+v[0-9][^\s]*(?:\/go\.mod)?\s+h1:/m, text)

  @doc "Determine whether `installed_version` falls inside a structured package entry's vulnerable ranges."
  @spec evaluate_package_version(String.t() | nil, map()) :: :vulnerable | :patched | :unknown
  def evaluate_package_version(nil, _sp), do: :unknown

  def evaluate_package_version(installed_version, sp) when is_binary(installed_version) do
    ranges = List.wrap(sp["ranges"]) |> Enum.filter(&is_map/1)
    explicit_versions = List.wrap(sp["versions"]) |> Enum.filter(&is_binary/1)
    fixed_versions = List.wrap(sp["fixed"]) |> Enum.filter(&is_binary/1)

    cond do
      ranges != [] ->
        if Enum.any?(ranges, &version_in_range?(installed_version, &1)),
          do: :vulnerable,
          else: :patched

      explicit_versions != [] ->
        if Enum.any?(explicit_versions, &(compare_versions(installed_version, &1) == :eq)),
          do: :vulnerable,
          else: :patched

      fixed_versions != [] ->
        evaluate_against_fixed_list(installed_version, fixed_versions)

      true ->
        :unknown
    end
  end

  @doc """
  Compare two SemVer 2.0.0 / dotted-numeric version strings (`:lt`, `:eq`, or `:gt`).
  Implements SemVer 2.0.0 §11.4 dot-separated prerelease identifier comparison
  (numeric identifiers compared numerically, numeric < alphanumeric).
  """
  @spec compare_versions(String.t(), String.t()) :: :lt | :eq | :gt
  def compare_versions(a, b) when is_binary(a) and is_binary(b) do
    {nums_a, pre_a} = parse_version_tuple(a)
    {nums_b, pre_b} = parse_version_tuple(b)

    case compare_numeric_lists(nums_a, nums_b) do
      :eq -> compare_prerelease(pre_a, pre_b)
      other -> other
    end
  end

  # --- JSON Manifest & SBOM parsers ---

  defp parse_json_manifest(text) do
    case Jason.decode(text) do
      {:ok, %{"bomFormat" => "CycloneDX"} = map} -> parse_cyclonedx_sbom(map)
      {:ok, %{"spdxVersion" => _} = map} -> parse_spdx_sbom(map)
      {:ok, %{"lockfileVersion" => _} = map} -> parse_package_lock_json(map)
      {:ok, %{"packages" => pkgs} = map} when is_list(pkgs) -> parse_composer_lock(map)
      {:ok, %{"require" => req} = map} when is_map(req) -> parse_composer_json(map)
      {:ok, %{} = map} -> parse_package_json(map)
      _ -> parse_plain_or_requirements(text)
    end
  end

  defp parse_cyclonedx_sbom(map) do
    map
    |> Map.get("components", [])
    |> List.wrap()
    |> Enum.flat_map(&cyclonedx_component_to_pkg/1)
  end

  defp cyclonedx_component_to_pkg(%{"purl" => purl} = comp) when is_binary(purl) do
    case parse_purl(purl) do
      {:ok, pkg} -> [%{pkg | version: pkg.version || clean_version(comp["version"])}]
      :error -> fallback_sbom_component(comp["name"], comp["version"])
    end
  end

  defp cyclonedx_component_to_pkg(%{"name" => name} = comp),
    do: fallback_sbom_component(name, comp["version"])

  defp cyclonedx_component_to_pkg(_other), do: []

  defp parse_spdx_sbom(map) do
    map
    |> Map.get("packages", [])
    |> List.wrap()
    |> Enum.flat_map(&spdx_package_to_pkg/1)
  end

  defp spdx_package_to_pkg(%{} = pkg) do
    purl =
      pkg
      |> Map.get("externalRefs", [])
      |> List.wrap()
      |> Enum.find_value(fn
        %{"referenceType" => "purl", "referenceLocator" => loc} when is_binary(loc) -> loc
        _ -> nil
      end)

    case purl && parse_purl(purl) do
      {:ok, parsed} -> [%{parsed | version: parsed.version || clean_version(pkg["versionInfo"])}]
      _ -> fallback_sbom_component(pkg["name"], pkg["versionInfo"])
    end
  end

  defp spdx_package_to_pkg(_other), do: []

  defp fallback_sbom_component(name, version) when is_binary(name) and name != "" do
    [%{ecosystem: nil, name: String.downcase(String.trim(name)), version: clean_version(version)}]
  end

  defp fallback_sbom_component(_name, _version), do: []

  defp parse_purl("pkg:" <> rest) do
    without_qualifiers = rest |> String.split(["?", "#"], parts: 2) |> hd()

    case String.split(without_qualifiers, "/", parts: 2) do
      [raw_type, remainder] when remainder != "" ->
        eco = Map.get(@purl_ecosystems, String.downcase(raw_type), String.downcase(raw_type))
        {raw_name, raw_ver} = split_purl_version(remainder)
        name = raw_name |> safe_uri_decode() |> String.trim() |> String.downcase()

        if name != "",
          do: {:ok, %{ecosystem: eco, name: name, version: clean_version(raw_ver)}},
          else: :error

      _ ->
        :error
    end
  end

  defp parse_purl(_other), do: :error

  defp split_purl_version(remainder) do
    case String.split(remainder, "@", parts: 2) do
      [name, ver] -> {name, safe_uri_decode(ver)}
      [name] -> {name, nil}
    end
  end

  defp safe_uri_decode(str) do
    URI.decode(str)
  rescue
    ArgumentError -> str
  end

  defp parse_package_lock_json(map) do
    from_packages =
      case map["packages"] do
        %{} = pkgs ->
          for {path, info} <- pkgs, is_map(info), String.contains?(path, "node_modules/") do
            name = path |> String.split("node_modules/") |> List.last() |> String.downcase()
            %{ecosystem: "npm", name: name, version: clean_version(info["version"])}
          end

        _ ->
          []
      end

    from_deps =
      case map["dependencies"] do
        %{} = deps ->
          for {name, info} <- deps, is_map(info) do
            %{
              ecosystem: "npm",
              name: String.downcase(name),
              version: clean_version(info["version"])
            }
          end

        _ ->
          []
      end

    from_packages ++ from_deps
  end

  defp parse_package_json(map) do
    sections = [
      map["dependencies"] || %{},
      map["devDependencies"] || %{},
      map["peerDependencies"] || %{},
      map["optionalDependencies"] || %{}
    ]

    for section when is_map(section) <- sections, {name, spec} <- section do
      %{ecosystem: "npm", name: String.downcase(name), version: clean_version(spec)}
    end
  end

  defp parse_composer_lock(map) do
    pkgs = List.wrap(map["packages"]) ++ List.wrap(map["packages-dev"])

    for %{"name" => name} = pkg <- pkgs, is_binary(name) do
      %{
        ecosystem: "packagist",
        name: String.downcase(String.trim(name)),
        version: clean_version(pkg["version"])
      }
    end
  end

  defp parse_composer_json(map) do
    sections = [map["require"] || %{}, map["require-dev"] || %{}]

    for section when is_map(section) <- sections,
        {name, spec} <- section,
        name != "php" and not String.starts_with?(name, "ext-") do
      %{
        ecosystem: "packagist",
        name: String.downcase(String.trim(name)),
        version: clean_version(spec)
      }
    end
  end

  # --- Lockfile parsers (pnpm, yarn, Gemfile, mix, Cargo, uv, poetry, Go) ---

  defp parse_pnpm_lock(text) do
    text
    |> String.split(~r/\r?\n/)
    |> Enum.flat_map(&parse_pnpm_line/1)
  end

  defp parse_pnpm_line(line) when byte_size(line) > 300, do: []

  defp parse_pnpm_line(line) do
    case Regex.run(@pnpm_line_re, line) do
      [_, name, ver] ->
        case clean_version(ver) do
          nil -> []
          cleaned -> [%{ecosystem: "npm", name: String.downcase(name), version: cleaned}]
        end

      _ ->
        []
    end
  end

  defp parse_yarn_lock(text) do
    text
    |> String.split(~r/\r?\n\r?\n+/)
    |> Enum.flat_map(&parse_yarn_block/1)
  end

  defp parse_yarn_block(block) do
    trimmed = String.trim(block)

    if trimmed == "" or String.starts_with?(trimmed, "#") or
         String.starts_with?(trimmed, "__metadata:") do
      []
    else
      header = trimmed |> String.split(~r/\r?\n/, parts: 2) |> hd()

      with name when is_binary(name) <- extract_yarn_name(header),
           ver when is_binary(ver) <- extract_yarn_version(trimmed) do
        [%{ecosystem: "npm", name: name, version: ver}]
      else
        _ -> []
      end
    end
  end

  defp extract_yarn_name(header) do
    first_spec =
      header
      |> String.trim_trailing(":")
      |> String.split(",", parts: 2)
      |> hd()
      |> String.trim()
      |> String.trim("\"")
      |> String.trim("'")

    case Regex.run(~r/\A((?:@[^@\/\s]+\/)?[^@\s]+)@/, first_spec) do
      [_, name] -> String.downcase(name)
      _ -> nil
    end
  end

  defp extract_yarn_version(block) do
    case Regex.run(~r/^\s+version(?:\s+"([^"]+)"|:\s*([^\s"]+))/m, block) do
      [_, v1] when v1 != "" -> clean_version(v1)
      [_, "", v2] -> clean_version(v2)
      _ -> nil
    end
  end

  defp parse_gemfile_lock(text) do
    Regex.scan(~r/^\s{4}([a-zA-Z0-9._-]+)\s+\(([0-9][^)\s]*)\)\s*$/m, text)
    |> Enum.map(fn [_, name, ver] ->
      %{ecosystem: "rubygems", name: String.downcase(name), version: clean_version(ver)}
    end)
  end

  defp parse_mix_lock(text) do
    case Regex.scan(~r/"([a-z0-9_]+)":\s*\{:hex,\s*:[a-z0-9_]+,\s*"([^"]+)"/i, text) do
      [] ->
        Regex.scan(~r/"([a-z0-9_]+)":\s*\{:hex,/i, text)
        |> Enum.map(fn [_, name] ->
          %{ecosystem: "hex", name: String.downcase(name), version: nil}
        end)

      matches ->
        Enum.map(matches, fn [_, name, ver] ->
          %{ecosystem: "hex", name: String.downcase(name), version: clean_version(ver)}
        end)
    end
  end

  defp parse_toml_lock(text) do
    ecosystem = toml_lock_ecosystem(text)

    text
    |> String.split(~r/^\s*\[\[package\]\]\s*$/m)
    |> Enum.drop(1)
    |> Enum.flat_map(&parse_toml_package_block(&1, ecosystem))
  end

  defp toml_lock_ecosystem(text) do
    python_markers = [
      "requires-python",
      "pypi.org",
      "python-versions",
      "[metadata]\nlock-version"
    ]

    if Enum.any?(python_markers, &String.contains?(text, &1)), do: "pypi", else: "cargo"
  end

  defp parse_toml_package_block(block, ecosystem) do
    name = regex_first_capture(~r/^\s*name\s*=\s*"([^"]+)"/m, block)
    version = regex_first_capture(~r/^\s*version\s*=\s*"([^"]+)"/m, block) |> clean_version()

    case name && String.downcase(String.trim(name)) do
      n when is_binary(n) and n != "" -> [%{ecosystem: ecosystem, name: n, version: version}]
      _ -> []
    end
  end

  defp regex_first_capture(pattern, text) do
    case Regex.run(pattern, text) do
      [_, value] -> value
      _ -> nil
    end
  end

  defp parse_cargo_toml(text) do
    string_deps =
      Regex.scan(~r/^\s*([a-zA-Z0-9_-]+)\s*=\s*"([^"]+)"/m, text)
      |> Enum.map(fn [_, name, ver] -> {String.downcase(name), clean_version(ver)} end)

    table_deps =
      Regex.scan(~r/^\s*([a-zA-Z0-9_-]+)\s*=\s*\{[^}]*version\s*=\s*"([^"]+)"/m, text)
      |> Enum.map(fn [_, name, ver] -> {String.downcase(name), clean_version(ver)} end)

    meta_keys =
      ~w(name version edition authors license description repository homepage documentation readme)

    (string_deps ++ table_deps)
    |> Enum.reject(fn {name, _ver} -> name in meta_keys end)
    |> Enum.map(fn {name, ver} -> %{ecosystem: "cargo", name: name, version: ver} end)
  end

  defp parse_go_mod(text) do
    Regex.scan(~r/^\s*([a-z0-9.-]+\/[a-z0-9._\/-]+)\s+(v[0-9][^\s]*)/im, text)
    |> Enum.map(fn [_, mod, ver] ->
      %{ecosystem: "go", name: String.downcase(mod), version: clean_version(ver)}
    end)
  end

  defp parse_go_sum(text) do
    Regex.scan(~r/^([a-z0-9.-]+\/[a-z0-9._\/-]+)\s+(v[0-9][^\s\/]*)(?:\/go\.mod)?\s+h1:/im, text)
    |> Enum.map(fn [_, mod, ver] ->
      %{ecosystem: "go", name: String.downcase(mod), version: clean_version(ver)}
    end)
  end

  defp parse_plain_or_requirements(text) do
    text
    |> String.splitter(["\r\n", "\n", "\r", ","])
    |> Stream.take(@max_plain_lines)
    |> Stream.flat_map(&parse_manifest_line/1)
    |> Enum.take(@max_packages * 2)
  end

  defp parse_manifest_line(line) when byte_size(line) > @max_plain_line_bytes, do: []

  defp parse_manifest_line(line) do
    cleaned = line |> String.split("#", parts: 2) |> hd() |> String.trim()

    cond do
      cleaned == "" or String.starts_with?(cleaned, "-") -> []
      String.contains?(cleaned, ":") -> parse_ecosystem_line(cleaned)
      true -> parse_bare_line(cleaned)
    end
  end

  defp parse_ecosystem_line(cleaned) do
    case String.split(cleaned, ":", parts: 2) do
      [eco, rest] ->
        {name, ver} = split_name_and_version(rest)
        wrap_parsed(String.downcase(String.trim(eco)), name, ver)

      _ ->
        []
    end
  end

  defp parse_bare_line(cleaned) do
    {name, ver} = split_name_and_version(cleaned)
    wrap_parsed(nil, name, ver)
  end

  defp wrap_parsed(_eco, "", _ver), do: []
  defp wrap_parsed(eco, name, ver), do: [%{ecosystem: eco, name: name, version: ver}]

  defp split_name_and_version(raw) do
    trimmed = String.trim(raw)

    with nil <- match_pair(@scoped_at_re, trimmed),
         nil <- match_pair(@pkg_at_re, trimmed),
         nil <- match_pair(@req_spec_re, trimmed),
         nil <- match_pair(@space_ver_re, trimmed) do
      {clean_pkg_name(trimmed), nil}
    end
  end

  defp match_pair(pattern, text) do
    case Regex.run(pattern, text) do
      [_, name, ver] -> {String.downcase(name), clean_version(ver)}
      _ -> nil
    end
  end

  defp clean_pkg_name(raw) do
    raw
    |> String.trim()
    |> String.split(~r/[=<>!~;\[\s]/, parts: 2)
    |> hd()
    |> String.trim()
    |> String.downcase()
  end

  defp clean_version(ver) when is_binary(ver) do
    trimmed =
      ver
      |> String.trim()
      |> String.replace(~r/\A[\^~v=<>!\s]+/, "")
      |> String.split(~r/[\s,|]+/, parts: 2)
      |> hd()
      |> String.trim()

    if Regex.match?(@clean_ver_re, trimmed), do: trimmed, else: nil
  end

  defp clean_version(_other), do: nil

  defp normalize_package_entry(%{"name" => name} = entry) when is_binary(name),
    do: build_normalized_entry(name, entry["ecosystem"], entry["version"])

  defp normalize_package_entry(%{name: name} = entry) when is_binary(name),
    do: build_normalized_entry(name, entry[:ecosystem], entry[:version])

  defp normalize_package_entry(name) when is_binary(name), do: parse_plain_or_requirements(name)
  defp normalize_package_entry(_other), do: []

  defp build_normalized_entry(name, raw_eco, raw_ver) do
    {cleaned, inline_ver} = split_name_and_version(name)
    eco = if is_binary(raw_eco), do: String.downcase(String.trim(raw_eco))
    ver = clean_version(raw_ver) || inline_ver
    if cleaned == "", do: [], else: [%{ecosystem: eco, name: cleaned, version: ver}]
  end

  defp dedupe_packages(packages) do
    packages
    |> Enum.reduce(%{}, fn pkg, acc ->
      key = {pkg.ecosystem, CveIndex.canonical_name(pkg.ecosystem, pkg.name)}
      Map.update(acc, key, pkg, &prefer_versioned(&1, pkg))
    end)
    |> Map.values()
  end

  defp prefer_versioned(%{version: nil}, %{version: ver} = pkg) when not is_nil(ver), do: pkg
  defp prefer_versioned(existing, _pkg), do: existing

  # --- O(P) Inverted-Index Matching & SemVer 2.0.0 Range Evaluation ---

  defp match_index(%{by_name: by_name, unstructured_by_token: unstructured}, packages) do
    {matched_by_post, cleared} =
      Enum.reduce(packages, {%{}, []}, fn pkg, acc ->
        acc
        |> match_structured_pkg(by_name, pkg)
        |> match_unstructured_pkg(unstructured, pkg)
      end)

    matches =
      Enum.map(matched_by_post, fn {_cve_id, {post, details}} ->
        build_cve_match(
          post,
          Enum.uniq_by(details, &{&1.name, &1.installed_version, &1.match_basis})
        )
      end)

    {matches, cleared}
  end

  defp match_structured_pkg(acc, by_name, pkg) do
    CveIndex.lookup_keys(pkg.ecosystem, pkg.name)
    |> Enum.flat_map(&Map.get(by_name, &1, []))
    |> Enum.reduce(acc, fn {post, sps}, state ->
      matching_sps = filter_compatible_ecosystem(sps, pkg.ecosystem)
      if matching_sps == [], do: state, else: classify_pkg(post, pkg, matching_sps, state)
    end)
  end

  defp match_unstructured_pkg(acc, _unstructured, %{name: name}) when byte_size(name) < 3, do: acc

  defp match_unstructured_pkg({matched_map, cleared}, unstructured, pkg) do
    posts = Map.get(unstructured, String.downcase(pkg.name), [])

    next_map =
      Enum.reduce(posts, matched_map, fn post, acc ->
        detail = build_match_detail(pkg, pkg.ecosystem, [], :text_fallback)
        put_post_detail(acc, post, detail)
      end)

    {next_map, cleared}
  end

  defp filter_compatible_ecosystem(sps, eco) when eco in [nil, ""], do: sps

  defp filter_compatible_ecosystem(sps, eco) do
    Enum.filter(sps, fn sp ->
      pkg_eco = String.downcase(sp["ecosystem"] || "")
      pkg_eco in ["", "product", eco]
    end)
  end

  defp classify_pkg(post, pkg, matching_sps, {matched_map, cleared_acc}) do
    fixed_all = matching_sps |> Enum.flat_map(&List.wrap(&1["fixed"])) |> Enum.uniq()
    eco = pkg.ecosystem || List.first(matching_sps)["ecosystem"]
    outcomes = Enum.map(matching_sps, &evaluate_package_version(pkg.version, &1))

    cond do
      :vulnerable in outcomes ->
        {put_post_detail(
           matched_map,
           post,
           build_match_detail(pkg, eco, fixed_all, :version_range)
         ), cleared_acc}

      Enum.all?(outcomes, &(&1 == :patched)) ->
        cleared = %{
          cve_id: post.cve_now_id,
          package: pkg.name,
          ecosystem: eco,
          installed_version: pkg.version,
          fixed_versions: fixed_all,
          reason: "patched_version"
        }

        {matched_map, [cleared | cleared_acc]}

      true ->
        basis = if pkg.version, do: :name_no_ranges, else: :unversioned_name

        {put_post_detail(matched_map, post, build_match_detail(pkg, eco, fixed_all, basis)),
         cleared_acc}
    end
  end

  defp put_post_detail(matched_map, post, detail) do
    Map.update(matched_map, post.cve_now_id, {post, [detail]}, fn {p, list} ->
      {p, [detail | list]}
    end)
  end

  defp build_match_detail(pkg, eco, fixed_all, basis) do
    %{
      name: pkg.name,
      ecosystem: eco,
      installed_version: pkg.version,
      fixed_versions: fixed_all,
      match_basis: basis
    }
  end

  defp version_in_range?(ver, range) do
    introduced_ok?(ver, range["introduced"]) and
      before_fixed?(ver, range["fixed"]) and
      within_last_affected?(ver, range["last_affected"])
  end

  defp introduced_ok?(_ver, bound) when bound in [nil, "", "0"], do: true
  defp introduced_ok?(ver, bound), do: compare_versions(ver, bound) in [:eq, :gt]

  defp before_fixed?(_ver, bound) when bound in [nil, ""], do: true
  defp before_fixed?(ver, bound), do: compare_versions(ver, bound) == :lt

  defp within_last_affected?(_ver, bound) when bound in [nil, ""], do: true
  defp within_last_affected?(ver, bound), do: compare_versions(ver, bound) in [:lt, :eq]

  defp evaluate_against_fixed_list(installed, fixed_versions) do
    {inst_nums, _} = parse_version_tuple(installed)
    inst_major = List.first(inst_nums)

    same_major =
      Enum.filter(fixed_versions, fn fv ->
        {f_nums, _} = parse_version_tuple(fv)
        List.first(f_nums) == inst_major
      end)

    candidates = if same_major != [], do: same_major, else: fixed_versions

    if Enum.any?(candidates, &(compare_versions(installed, &1) in [:eq, :gt])),
      do: :patched,
      else: :vulnerable
  end

  defp parse_version_tuple(raw) do
    trimmed = raw |> String.trim() |> String.replace(~r/\Av/i, "")
    without_build = trimmed |> String.split("+", parts: 2) |> hd()

    {core, pre} =
      case String.split(without_build, "-", parts: 2) do
        [c, p] when p != "" -> {c, p}
        [c | _] -> {c, nil}
      end

    nums =
      core
      |> String.split(".")
      |> Enum.map(fn part ->
        case Integer.parse(part) do
          {n, _} -> n
          :error -> 0
        end
      end)

    {nums, pre}
  end

  defp compare_numeric_lists([], []), do: :eq
  defp compare_numeric_lists([a | ta], []), do: compare_numeric_lists([a | ta], [0])
  defp compare_numeric_lists([], [b | tb]), do: compare_numeric_lists([0], [b | tb])
  defp compare_numeric_lists([a | _], [b | _]) when a < b, do: :lt
  defp compare_numeric_lists([a | _], [b | _]) when a > b, do: :gt
  defp compare_numeric_lists([a | ta], [a | tb]), do: compare_numeric_lists(ta, tb)

  defp compare_prerelease(nil, nil), do: :eq
  defp compare_prerelease(nil, _pre), do: :gt
  defp compare_prerelease(_pre, nil), do: :lt

  defp compare_prerelease(a, b) do
    compare_pre_parts(String.split(a, "."), String.split(b, "."))
  end

  defp compare_pre_parts([], []), do: :eq
  defp compare_pre_parts([], [_ | _]), do: :lt
  defp compare_pre_parts([_ | _], []), do: :gt

  defp compare_pre_parts([ha | ta], [hb | tb]) do
    case compare_pre_ident(parse_pre_ident(ha), parse_pre_ident(hb)) do
      :eq -> compare_pre_parts(ta, tb)
      other -> other
    end
  end

  defp parse_pre_ident(part) do
    case Integer.parse(part) do
      {n, ""} when n >= 0 -> {:num, n}
      _ -> {:str, part}
    end
  end

  defp compare_pre_ident({:num, a}, {:num, b}) when a < b, do: :lt
  defp compare_pre_ident({:num, a}, {:num, b}) when a > b, do: :gt
  defp compare_pre_ident({:num, _}, {:str, _}), do: :lt
  defp compare_pre_ident({:str, _}, {:num, _}), do: :gt
  defp compare_pre_ident({:str, a}, {:str, b}) when a < b, do: :lt
  defp compare_pre_ident({:str, a}, {:str, b}) when a > b, do: :gt
  defp compare_pre_ident(_a, _b), do: :eq

  defp build_cve_match(post, matched_details) do
    facts = post.cve_facts || %{}

    %{
      kind: :cve,
      id: post.cve_now_id,
      title: post.title,
      product: Map.get(facts, :product),
      severity: Map.get(facts, :severity),
      score: Map.get(facts, :score),
      exploited: Map.get(facts, :exploited, false),
      fix_available: Map.get(facts, :fix_available, false),
      ecosystems: Map.get(facts, :ecosystems, []),
      kev_due_date: Map.get(facts, :kev_due_date),
      epss_score: Map.get(facts, :epss_score),
      cwe: Map.get(facts, :cwe, []),
      ssvc: Map.get(facts, :ssvc),
      poc_signals: Map.get(facts, :poc_signals, []),
      matched_packages: matched_details |> Enum.map(& &1.name) |> Enum.uniq(),
      matched_details: matched_details,
      reply_count: post.reply_count || 0,
      patchbay_path: PostAddress.path(post),
      cve_now_url: "https://cve.now/#{post.cve_now_id}",
      modified_at: post.cve_now_modified_at
    }
  end

  defp match_briefings(briefings, packages) do
    pkg_names = MapSet.new(packages, & &1.name)

    Enum.flat_map(briefings, fn incident ->
      haystack = String.downcase("#{incident.title} #{incident.summary} #{incident.tag}")

      tokens =
        ~r/[a-z0-9][a-z0-9._\/-]{2,}/
        |> Regex.scan(haystack)
        |> MapSet.new(&hd/1)

      matched = MapSet.intersection(pkg_names, tokens) |> MapSet.to_list() |> Enum.sort()
      if matched == [], do: [], else: [build_briefing_match(incident, matched)]
    end)
  end

  defp build_briefing_match(incident, matched) do
    %{
      kind: :briefing,
      id: incident.name,
      title: incident.title,
      product: incident.post_site,
      severity: :critical,
      score: nil,
      exploited: incident.status == :active,
      fix_available: true,
      ecosystems: [],
      kev_due_date: nil,
      epss_score: nil,
      cwe: [],
      ssvc: nil,
      poc_signals: [],
      matched_packages: matched,
      matched_details:
        Enum.map(matched, fn name ->
          %{
            name: name,
            ecosystem: nil,
            installed_version: nil,
            fixed_versions: [],
            match_basis: :briefing_keyword
          }
        end),
      reply_count: 0,
      patchbay_path: "/patchbay/incidents/#{incident.name}",
      cve_now_url: nil,
      modified_at: nil
    }
  end
end
