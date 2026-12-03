#!/usr/bin/env bash
# CI-onafhankelijke entrypoint voor de hele uitrol.
#
# Vereist: terraform en een ingelogde Azure CLI (az login / OIDC-login van de CI-tool).
# Elke CI-adapter (Azure DevOps, GitHub Actions, ...) doet alleen: inloggen + dit script aanroepen.
#
# Gebruik:
#   scripts/deploy.sh plan  all              plan alle lagen voor alle omgevingen (pull request)
#   scripts/deploy.sh plan  platform         plan laag 10-platform
#   scripts/deploy.sh apply platform         apply laag 10-platform (één state voor de organisatie)
#   scripts/deploy.sh plan  <env> [laag]     plan lagen 20-40 (of één laag) voor één omgeving
#   scripts/deploy.sh apply <env> [laag]     apply lagen 20-40 (of één laag) voor één omgeving
#   scripts/deploy.sh envs                   toon de omgevingen uit envs/environments.txt
#   scripts/deploy.sh envs-json              idem als JSON-array (voor matrix-builds)
#   scripts/deploy.sh validate <all|platform|env>   terraform validate per laag (init met backend)
#   scripts/deploy.sh <plan|apply|destroy> free-edition   testvariant zonder Azure (laag 90)
#
# Omgevingsvariabelen (optioneel):
#   TF_LOCK_TIMEOUT   wachttijd op de state-lock (standaard 5m)
#   TF_PLAN_DIR       map waarin plannen als bestand worden bewaard (standaard: niet bewaren)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_LAYERS=(20-network 30-workspace 40-workspace-config)
LOCK_TIMEOUT="${TF_LOCK_TIMEOUT:-5m}"

die() { echo "FOUT: $*" >&2; exit 1; }

read_envs() {
  grep -vE '^[[:space:]]*(#|$)' "$ROOT/envs/environments.txt" | tr -d '\r' | sed 's/[[:space:]]//g'
}

group_start() { if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::group::$*"; elif [[ -n "${TF_BUILD:-}" ]]; then echo "##[group]$*"; else echo "=== $* ==="; fi; }
group_end()   { if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::endgroup::"; elif [[ -n "${TF_BUILD:-}" ]]; then echo "##[endgroup]"; fi; }

# Testvariant voor Databricks Free Edition: geen Azure, eigen state-keuze.
#   Lokaal:  state in layers/90-free-edition/terraform.tfstate
#   CI:      HCP Terraform; zet TF_CLOUD_ORGANIZATION (+ TF_TOKEN_app_terraform_io of
#            een CLI-credential) en optioneel TF_FREE_WORKSPACE (standaard databricks-free-edition)
run_free_edition() {
  local action="$1"
  local dir="$ROOT/layers/90-free-edition"
  local override="$dir/zz_backend_override.tf"
  local -a varfile=(-var-file="$ROOT/envs/free-edition.tfvars")

  [[ -n "${DATABRICKS_HOST:-}" ]] || die "DATABRICKS_HOST is niet gezet (URL van je Free Edition-workspace)"
  [[ -n "${DATABRICKS_TOKEN:-}${DATABRICKS_CLIENT_ID:-}" ]] || die "zet DATABRICKS_TOKEN of DATABRICKS_CLIENT_ID + DATABRICKS_CLIENT_SECRET"

  rm -f "$override"
  # -reconfigure mag niet bij HCP Terraform (cloud-blok), wel bij lokale state
  local -a init_opts=(-input=false)
  if [[ -n "${TF_CLOUD_ORGANIZATION:-}" ]]; then
    cat > "$override" <<EOF
terraform {
  cloud {
    workspaces {
      name = "${TF_FREE_WORKSPACE:-databricks-free-edition}"
    }
  }
}
EOF
    echo "State: HCP Terraform, organisatie $TF_CLOUD_ORGANIZATION"
  else
    if [[ -n "${CI:-}${TF_BUILD:-}" && "$action" != "plan" && "$action" != "validate" ]]; then
      die "in CI zonder TF_CLOUD_ORGANIZATION gaat de state na de run verloren; alleen plan is toegestaan"
    fi
    echo "State: lokaal ($dir/terraform.tfstate)"
    init_opts+=(-reconfigure)
  fi

  group_start "$action 90-free-edition"
  (
    cd "$dir"
    terraform init "${init_opts[@]}"
    case "$action" in
      plan)     terraform plan -input=false -lock-timeout="$LOCK_TIMEOUT" "${varfile[@]}" ;;
      apply)    terraform apply -input=false -lock-timeout="$LOCK_TIMEOUT" -auto-approve "${varfile[@]}" ;;
      destroy)  terraform destroy -input=false -lock-timeout="$LOCK_TIMEOUT" -auto-approve "${varfile[@]}" ;;
      validate) terraform validate ;;
      *) die "onbekende actie '$action' (plan|apply|destroy|validate)" ;;
    esac
  )
  group_end
}

run_layer() {
  local action="$1" layer="$2" env="$3"
  local dir="$ROOT/layers/$layer" key
  local -a varfiles=(-var-file="$ROOT/envs/common.tfvars")

  [[ -d "$dir" ]] || die "laag '$layer' bestaat niet"
  if [[ "$layer" == "10-platform" ]]; then
    key="10-platform/global.tfstate"
  else
    [[ -f "$ROOT/envs/$env.tfvars" ]] || die "envs/$env.tfvars ontbreekt"
    key="$layer/$env.tfstate"
    varfiles+=(-var-file="$ROOT/envs/$env.tfvars")
  fi

  # Gedeelde bestanden (versions, variables, backend) in de laag zetten.
  for f in "$ROOT"/shared/*.tf; do cp "$f" "$dir/zz_shared_$(basename "$f")"; done

  group_start "$action $layer ($env)"
  (
    cd "$dir"
    terraform init -input=false -reconfigure \
      -backend-config="$ROOT/envs/backend.hcl" \
      -backend-config="key=$key"

    case "$action" in
      plan)
        if [[ -n "${TF_PLAN_DIR:-}" ]]; then
          mkdir -p "$TF_PLAN_DIR"
          terraform plan -input=false -lock-timeout="$LOCK_TIMEOUT" "${varfiles[@]}" -out="$TF_PLAN_DIR/${layer}_${env}.tfplan"
        else
          terraform plan -input=false -lock-timeout="$LOCK_TIMEOUT" "${varfiles[@]}"
        fi
        ;;
      apply)
        terraform apply -input=false -lock-timeout="$LOCK_TIMEOUT" -auto-approve "${varfiles[@]}"
        ;;
      validate)
        terraform validate
        ;;
      *) die "onbekende actie '$action' (plan|apply|validate)" ;;
    esac
  )
  group_end
}

main() {
  local action="${1:-}" target="${2:-}" only_layer="${3:-}"
  if [[ "$action" == "envs" ]]; then read_envs; return; fi
  if [[ "$action" == "envs-json" ]]; then
    read_envs | awk 'BEGIN{printf "["} {printf "%s\"%s\"", (NR>1?",":""), $0} END{print "]"}'
    return
  fi

  command -v terraform >/dev/null || die "terraform niet gevonden (zie scripts/ensure-terraform.sh)"
  [[ -n "$action" && -n "$target" ]] || die "gebruik: deploy.sh <plan|apply|validate> <all|platform|env|free-edition> [laag]"

  if [[ "$target" == "free-edition" ]]; then run_free_edition "$action"; return; fi
  [[ "$action" != "destroy" ]] || die "destroy is alleen toegestaan voor de testvariant free-edition"

  mapfile -t ENVS < <(read_envs)
  [[ ${#ENVS[@]} -gt 0 ]] || die "geen omgevingen in envs/environments.txt"

  case "$target" in
    platform)
      run_layer "$action" 10-platform global
      ;;
    all)
      [[ "$action" != "apply" ]] || die "'apply all' is bewust niet toegestaan; rol platform en daarna elke omgeving apart uit"
      run_layer "$action" 10-platform global
      for e in "${ENVS[@]}"; do
        for l in "${ENV_LAYERS[@]}"; do run_layer "$action" "$l" "$e"; done
      done
      ;;
    *)
      printf '%s\n' "${ENVS[@]}" | grep -qx "$target" || die "onbekende omgeving '$target' (zie envs/environments.txt)"
      local -a layers=("${ENV_LAYERS[@]}")
      [[ -z "$only_layer" ]] || layers=("$only_layer")
      for l in "${layers[@]}"; do run_layer "$action" "$l" "$target"; done
      ;;
  esac
}

main "$@"
