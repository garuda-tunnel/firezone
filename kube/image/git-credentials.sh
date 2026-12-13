#!/bin/sh
# Git credential protocol data, returned only for the selected HTTPS namespace.
set -eu
[ "$1" = get ] || exit 0
protocol='' host='' path=''
while IFS='=' read -r key value; do
  case "$key" in protocol) protocol=$value ;; host) host=$value ;; path) path=$value ;; esac
done
case "${SOURCES_PREFIX:?}" in https://*) ;; *) exit 1 ;; esac
authority_path=${SOURCES_PREFIX#https://}
expected_host=${authority_path%%/*}
namespace=${authority_path#*/}
[ "$protocol" = https ] && [ "$host" = "$expected_host" ] || exit 0
case "$path" in "$namespace/"*) ;; *) exit 0 ;; esac
[ -r /run/secrets/git_credentials ] || exit 1
secret_protocol=$(sed -n 's/^protocol=//p' /run/secrets/git_credentials)
secret_host=$(sed -n 's/^host=//p' /run/secrets/git_credentials)
[ "$secret_protocol" = "$protocol" ] && [ "$secret_host" = "$host" ] || exit 1
cat /run/secrets/git_credentials
