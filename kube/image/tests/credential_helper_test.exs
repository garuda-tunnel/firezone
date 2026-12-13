# Isolated helper protocol tests; synthetic data only, never CI credentials.
# Run as root in the dependency-surface job's disposable container.
ExUnit.start()

defmodule FzHttp.CredentialHelperTest do
  @moduledoc """
  Prevents release credentials from being returned for a different origin,
  protocol or namespace. Exercises the actual read-only Git helper.
  """
  use ExUnit.Case, async: false
  @helper Path.expand("../git-credentials.sh", __DIR__)
  @secret "protocol=https\nhost=git.example.net\nusername=fixture\npassword=synthetic-fixture\n"

  setup_all do
    File.mkdir_p!("/run/secrets")
    File.write!("/run/secrets/git_credentials", @secret)
    on_exit(fn -> File.rm!("/run/secrets/git_credentials") end)
    :ok
  end

  test "selected origin and namespace receive the complete credential protocol" do
    assert request("https", "git.example.net", "garuda/esaml.git") == {@secret, 0}
  end

  test "other origins, protocols and namespace lookalikes receive nothing" do
    for {protocol, host, path} <- [
          {"http", "git.example.net", "garuda/esaml.git"},
          {"https", "git.example.net.evil.example.net", "garuda/esaml.git"},
          {"https", "git.example.net:8443", "garuda/esaml.git"},
          {"https", "other.example.net", "garuda/esaml.git"},
          {"https", "git.example.net", "garuda-other/esaml.git"},
          {"https", "git.example.net", "other/esaml.git"}
        ] do
      assert request(protocol, host, path) == {"", 0}
    end
  end

  test "store and erase operations do not return or write credentials" do
    for operation <- ["store", "erase"] do
      assert System.cmd("sh", [@helper, operation],
               env: [{"SOURCES_PREFIX", "https://git.example.net/garuda"}]
             ) == {"", 0}

      assert File.read!("/run/secrets/git_credentials") == @secret
    end
  end

  defp request(protocol, host, path) do
    System.cmd(
      "sh",
      [
        "-c",
        ~s(printf 'protocol=%s\\nhost=%s\\npath=%s\\n\\n' "$1" "$2" "$3" | sh "$4" get),
        "helper-test",
        protocol,
        host,
        path,
        @helper
      ],
      env: [{"SOURCES_PREFIX", "https://git.example.net/garuda"}]
    )
  end
end
