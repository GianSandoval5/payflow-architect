#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R ops/chart "$work/chart"
cp db/01-roles.sh db/02-schema.sql "$work/chart/files/"
action=$1
shift
case "$action" in
  lint) helm lint "$work/chart" "$@" ;;
  template) helm template payflow "$work/chart" "$@" ;;
  deploy) helm upgrade --install payflow "$work/chart" --namespace payflow --atomic --timeout 12m "$@" ;;
  *) echo "Use lint, template or deploy" >&2; exit 1 ;;
esac
