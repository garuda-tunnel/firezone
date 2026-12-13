#!/bin/sh
# The private fetch and removal of its metadata occur within the same layer.
set -eu
# Only protected release builds mount the credential; its host is the private
# origin, so the origin never enters build args, history or logs.
if [ ! -r /run/secrets/git_credentials ]; then
  exec mix deps.get --only "$MIX_ENV"
fi
host=$(sed -n 's/^host=//p' /run/secrets/git_credentials)
[ -n "$host" ] || { echo "git_credentials has no host" >&2; exit 1; }
export SOURCES_PREFIX="https://$host/garuda"
export GIT_CONFIG_COUNT=3
export GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=
export GIT_CONFIG_KEY_1="credential.$SOURCES_PREFIX/.useHttpPath" GIT_CONFIG_VALUE_1=true
# A helper without "!" or an absolute path would run as `git credential-sh`.
export GIT_CONFIG_KEY_2="credential.$SOURCES_PREFIX/.helper" GIT_CONFIG_VALUE_2="!sh /app/git-credentials.sh"
trap 'rm -f /tmp/fetch-deps.log' EXIT
if ! (mix deps.unlock cidr esaml samly openid_connect && mix deps.get --only "$MIX_ENV") > /tmp/fetch-deps.log 2>&1; then
  echo "Private dependency fetch failed (origin and credential redacted):" >&2
  password=$(sed -n 's/^password=//p' /run/secrets/git_credentials)
  sed -e "s|$host|<gitlab>|g" -e "s|$password|<redacted>|g" /tmp/fetch-deps.log >&2
  exit 1
fi
# Later build steps use public manifest defaults and the fetched private SHAs.
# Remove origin metadata before this layer exists, including FETCH_HEAD/reflogs.
elixir -e '
prefix = System.fetch_env!("SOURCES_PREFIX")
# OTP 25 globs reject "**" inside braces.
files = ["mix.lock"] ++ Path.wildcard("deps/*/.git/{config,FETCH_HEAD}", match_dot: true) ++
  Path.wildcard("deps/*/.git/logs/**", match_dot: true)
for file <- files, File.regular?(file) do
  File.write!(file, String.replace(File.read!(file), prefix, "https://github.com/garuda-tunnel"))
end
'
