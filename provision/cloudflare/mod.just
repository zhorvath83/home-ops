set lazy
set quiet
set script-interpreter := ['bash', '-euo', 'pipefail']
set shell := ['bash', '-euo', 'pipefail', '-c']

tf_dir := justfile_dir() + '/provision/cloudflare'
# Shared `op run + tofu` prefix — every recipe wraps a single
# tofu subcommand with the same 1Password env injection.
tf := "op run --no-masking --env-file=./.env -- tofu"

[private]
[script]
default:
    just -l cloudflare

[doc('tofu init -upgrade (TF_VAR_* injected from ./.env via op run)')]
[script]
init:
    cd {{ tf_dir }} && {{ tf }} init -upgrade

[doc('tofu plan (TF_VAR_* injected from ./.env via op run)')]
[script]
plan:
    cd {{ tf_dir }} && {{ tf }} plan

[doc('tofu apply (TF_VAR_* injected from ./.env via op run)')]
[script]
apply:
    cd {{ tf_dir }} && {{ tf }} apply

[doc('tofu force-unlock <id> (TF_VAR_* injected from ./.env via op run)')]
[script]
unlock id:
    cd {{ tf_dir }} && {{ tf }} force-unlock {{ id }}
