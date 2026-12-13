# Standalone manifest contract: no dependencies or Firezone application are started.
# Run: elixir kube/image/tests/dependency_surface_test.exs
Mix.start()
ExUnit.start()

for app <- ["fz_http", "fz_wall"] do
  Code.require_file("../src/apps/#{app}/mix.exs", __DIR__)
  Mix.Project.pop()
end

defmodule FzHttp.DependencySurfaceTest do
  @moduledoc """
  Protects public-default and configurable fork resolution without compiling
  the vendored application. Wrong URLs/tags or a missing esaml override fail.
  """
  use ExUnit.Case, async: false

  test "four forks use the selected source prefix and retain their tags" do
    original = System.get_env("SOURCES_PREFIX")

    on_exit(fn ->
      if original,
        do: System.put_env("SOURCES_PREFIX", original),
        else: System.delete_env("SOURCES_PREFIX")
    end)

    for prefix <- [nil, "https://git.example.net/garuda"] do
      if prefix,
        do: System.put_env("SOURCES_PREFIX", prefix),
        else: System.delete_env("SOURCES_PREFIX")

      deps = FzHttp.MixProject.project()[:deps] ++ FzWall.MixProject.project()[:deps]

      for {name, repo, tag} <- [
            {:openid_connect, "openid_connect", "v2.0.0"},
            {:esaml, "esaml", "v5.0.0"},
            {:samly, "samly", "v2.0.0"},
            {:cidr, "cidr-elixir", "v2.0.0"}
          ] do
        {^name, options} = List.keyfind(deps, name, 0)
        assert options[:git] == "#{prefix || "https://github.com/garuda-tunnel"}/#{repo}.git"
        assert options[:tag] == tag
        refute Keyword.has_key?(options, :github)
        if name == :esaml, do: assert(options[:override] == true)
      end
    end
  end
end
