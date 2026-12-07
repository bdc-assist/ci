#!/usr/bin/env bash
# Renders charts/test-app (which uses charts/common) with every case in charts/test-app/cases/:
# ok-*.yaml must render and pass kubeconform (Kubernetes $K8S_VERSION schemas, strict);
# fail-*.yaml must make helm refuse to render. Usage, from the repo root: bash tests/charts.sh
set -euo pipefail
K8S_VERSION=${K8S_VERSION:-1.31.0}
KUBECONFORM=${KUBECONFORM:-ghcr.io/yannh/kubeconform:v0.8.0@sha256:faffaf43f95aa6425306e1ab8d6fcad72acb9049158f38e574c085ea1ec0f64e}
chart=charts/test-app
helm dependency update "$chart" >/dev/null
fail=0
for f in "$chart"/cases/*.yaml; do
  case=$(basename "$f" .yaml)
  err=$(mktemp)
  extra=(); [ -f "${f%.yaml}.override" ] && extra=(-f "${f%.yaml}.override")  # an environment's values on top
  if out=$(helm template t "$chart" -f "$f" "${extra[@]}" 2>"$err"); then
    if [[ $case == fail-* ]]; then echo "FAIL $case: rendered, expected a refusal"; fail=1; continue; fi
    if errs=$(docker run --rm -i "$KUBECONFORM" -strict -summary -kubernetes-version "$K8S_VERSION" - <<<"$out" 2>&1); then
      bad=0
      while IFS= read -r expr; do  # each "# assert: <yq expression>" must evaluate to true
        [ "$(yq ea "$expr" - <<<"$out" | grep -v '^---$' | sort -u)" = true ] || { echo "FAIL $case: assert $expr"; bad=1; fail=1; }
      done < <(sed -n 's/^# assert: //p' "$f")
      [ $bad = 0 ] && echo "ok   $case ($(grep -c '^kind:' <<<"$out") objects, $(grep -c '^# assert: ' "$f") asserts)"
    else echo "FAIL $case: kubeconform"; echo "$errs"; fail=1; fi
  else
    if [[ $case == ok-* ]]; then echo "FAIL $case: did not render"; cat "$err"; fail=1
    else
      want=$(sed -n 's/^# expect: //p' "$f")  # each fail-* case names the message it must be refused with
      if grep -qF "$want" "$err"; then echo "ok   $case: refused ($want)"
      else echo "FAIL $case: refused for another reason"; cat "$err"; fail=1; fi
    fi
  fi
  rm -f "$err"
done

# templates/chart/ (what repos copy) must render too, against the local common chart.
tmp=$(mktemp -d); cp -r templates/chart "$tmp/app"
sed -i -e 's|<repo>|example-app|g' -e 's|<one line: what the app is>|template check|' \
  -e "s|oci://ghcr.io/bdc-assist/charts|file://$PWD/charts/common|" -e 's|version: [0-9.]* *# a bdc-assist/ci tag.*|version: 0.0.0|' "$tmp/app/Chart.yaml"
sed -i 's|<repo>|example-app|' "$tmp/app/values.yaml"
if helm dependency update "$tmp/app" >/dev/null && out=$(helm template ci "$tmp/app" -f "$tmp/app/ci-values.yaml") \
   && docker run --rm -i "$KUBECONFORM" -strict -kubernetes-version "$K8S_VERSION" - <<<"$out" >/dev/null; then
  echo "ok   templates/chart ($(grep -c '^kind:' <<<"$out") objects)"
else echo "FAIL templates/chart"; fail=1; fi
rm -rf "$tmp"
exit $fail
