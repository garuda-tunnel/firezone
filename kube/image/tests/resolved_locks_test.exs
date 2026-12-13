# Run from src after deps.get. Private locks must never be committed or published.
ExUnit.start()

defmodule FzHttp.ResolvedLocksTest do
  @moduledoc """
  Checks actual fetched fork commits against remote tags and ensures relocking
  cannot silently repin unrelated Hex or Git dependencies.
  """
  use ExUnit.Case

  test "only four forks can change and each checkout matches its selected remote tag" do
    {committed, 0} = System.cmd("git", ["show", "HEAD:kube/image/src/mix.lock"])
    {before, _} = Code.eval_string(committed)
    {after_fetch, _} = Code.eval_file("mix.lock")
    forks = [:cidr, :esaml, :samly, :openid_connect]
    assert Map.drop(after_fetch, forks) == Map.drop(before, forks)

    prefix = System.get_env("SOURCES_PREFIX", "https://github.com/garuda-tunnel")

    for {name, repo, tag} <- [
          {:cidr, "cidr-elixir", "v2.0.0"},
          {:esaml, "esaml", "v5.0.0"},
          {:samly, "samly", "v2.0.0"},
          {:openid_connect, "openid_connect", "v2.0.0"}
        ] do
      url = "#{prefix}/#{repo}.git"
      assert {:git, ^url, sha, options} = after_fetch[name]
      assert options[:tag] == tag
      {checkout, 0} = System.cmd("git", ["-C", "deps/#{name}", "rev-parse", "HEAD"])
      assert String.trim(checkout) == sha

      {remote, 0} =
        System.cmd("git", [
          "ls-remote",
          "--exit-code",
          url,
          "refs/tags/#{tag}",
          "refs/tags/#{tag}^{}"
        ])

      refs =
        Map.new(String.split(remote, "\n", trim: true), fn row ->
          [hash, ref] = String.split(row)
          {ref, hash}
        end)

      assert sha == (refs["refs/tags/#{tag}^{}"] || refs["refs/tags/#{tag}"])
    end

    if System.get_env("SOURCES_PREFIX") == nil, do: assert(after_fetch == before)
  end
end
