# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Terragrunt configuration for the **delphi** landscape on AWS (`us-east-1`), which hosts the Argus CMDB (product name easycmdb; `argus` is the app alias used in stacks, resource names and the Postgres schema). There is no application code here. The API (`argus-api-lambda`) and SPA (`easycmdb-web`) live in sibling repos and publish onto resources created here.

There is no build or test suite. "Verifying" a change means a Terragrunt plan.

## Commands

Plans need a real `account.hcl` (gitignored) in the account folder: copy `account.hcl.example` and fill in IDs/profile. Always confirm the caller first; `root.hcl` pins `allowed_account_ids`, so a mismatched profile fails early.

```bash
aws sso login --profile aws-delphi-dev
aws sts get-caller-identity --profile aws-delphi-dev

# Plan one unit (the normal case)
cd aws-delphi-dev/us-east-1/argus/rds && terragrunt plan

# Plan every unit in an account (first run also creates the state bucket)
cd aws-delphi-dev && terragrunt plan --backend-bootstrap --all

# Formatting
terraform fmt -recursive tf-modules
terragrunt hcl fmt
```

Tool versions are pinned in `.github/terraform-versions.env` (Terraform must satisfy the modules' `required_version = "~> 1.14.0"`; change that file in the same PR when the constraint moves). The per-unit `before_hook` runs `tfenv use` when tfenv is installed.

## Architecture

- `root.hcl` — the single root include. Reads `account.hcl` + `region.hcl`, hardcodes `landscape = "delphi"`, derives `region_short` (`us-east-1` → `ue1`), generates `provider.tf` (default tags `Landscape`/`Environment`/`ProvisionedBy`) and the S3 backend `s3-delphi-<env>-ue1-<account_id>-terraform-state` with **S3 lockfile locking (no DynamoDB)**. It passes the merged account/region locals as `inputs`. When `GITHUB_ACTIONS` is set, the AWS `profile` is omitted so OIDC credentials are used.
- `aws-delphi-dev/` and `aws-delphi-prod/` are separate AWS accounts with mirrored unit trees. A change to one usually needs the same change in the other. Dev VPC is `10.0.0.0/21` (block `/20`), prod `10.0.48.0/21`. There is no `tst` folder yet.
- Each directory with a `terragrunt.hcl` is one unit. Units include the root via `find_in_parent_folders("root.hcl")` with `expose = true`, read shared values via `include.inputs.*`, source modules by relative path from `tf-modules/`, and wire cross-unit values through `dependency` blocks with `mock_outputs`.
- `tf-modules/` holds landscape-local modules (see `tf-modules/README.md` for the list). Modules must not hardcode landscape, env, account or app alias, and must not declare provider blocks.
- Argus dependency chain: `vpc`, `cognito`, `cloudwatch_logging`, `s3-lambda-artifacts` (account-wide) → `argus/{rds, iam-lambda_policy, ssm_param}` → `argus/lambda-argus_api` → `argus/api-gateway` → `argus/tls` → `argus/cloudfront` (serves the SPA and forwards `/api/*` to API Gateway) → `argus/dns_record`.
- The Lambda unit has an `ensure_lambda_zip` before-hook that uploads a placeholder zip to the artifact bucket if the key `argus/<env>/argus-argus_api.zip` is missing. Apply `s3-lambda-artifacts` first; the CI plan role cannot upload this object, so the placeholder must exist before CI plans the Lambda.
- `tls` and `dns_record` assume `dns_manager_role_arn` in `route53_account_id` (another account that owns the hosted zone).
- `argus/rds/initial-config.sql` is the Aurora bootstrap SQL, applied by hand. The `argus_lambda` DB password and other secrets are seeded outside Terraform. SSM params use `ignore_changes = [value]`; keep it that way.
- Public hostnames use the placeholder `example.net` in five unit files per account (cognito, lambda `CORS_ORIGIN`, cloudfront, tls, dns_record).

## CI (`.github/`)

PRs run a speculative plan (`terragrunt-plan.yml`, required check `Terragrunt plan`), posted as a PR comment. A merge to `main` re-plans and applies (`terragrunt-apply.yml`); prod waits on the `prod` GitHub Environment reviewers. `terragrunt-drift.yml` plans weekly and opens an issue on drift. Unit selection: `.github/scripts/select-units.sh` diffs the commit range. Changes to `root.hcl` or `tf-modules/` select **all** units in both accounts; otherwise it selects the changed units plus their dependents. A plan that destroys resources fails unless the PR has the `allow-destroy` label. CI writes `account.hcl` from Environment variables via `render-account-hcl.sh`. The OIDC provider and the IaC plan/apply role units (`github_oidc_provider`, `github_oidc_iac_plan`, `github_oidc_iac_apply`) are applied only from a laptop, because the pipeline may not widen its own trust.

## Conventions (from `.cursor/rules/`)

- **Clarify first and stay safe**: for non-trivial changes, restate the goal, ask questions, and present a plan (files, order, blast radius) before editing. Never run `apply`, `run --all apply`, `force-unlock`, or AWS write calls without explicit approval. Treat prod, IAM, DNS/TLS/CloudFront/WAF, state, RDS and networking as high-impact. Don't add `force_destroy`/`prevent_destroy = false` or drop `ignore_changes` without a stated reason. Never change `vpc_cidr` on an existing VPC, because that recreates it.
- **Naming**: `{component}-{app_alias|landscape}-{env}-{region_short}-{detail}{number}`, lowercase. App-scoped resources (Lambda, RDS, S3, API GW, CloudFront) use `argus` and get an `App_Alias` tag. Landscape-scoped resources (VPC, Cognito, shared buckets, IAM) use `delphi` and get no `App_Alias`. Every taggable resource gets a `Name` tag. Never redeclare the default tags. In this repo prod names include `prod` (e.g. `lambda-argus-prod-ue1-argus_api`), and S3 bucket names include the account id.
- **SSM paths**: `/{COMP}/{APP_ALIAS}/{NAME}`, all uppercase. Secrets use `SecureString` with a placeholder value.
- **Modules**: `main.tf`, `variables.tf`, `outputs.tf`, `providers.tf`, `README.md`. Variables and outputs are snake_case with `description` (variables also need `type`). Add new inputs with safe defaults instead of renaming existing ones.
- **Commit messages**: the Cursor rule requires a `PRDV-<n>: <imperative subject>` prefix. This repo's history doesn't follow it, so ask for the ticket number or confirm before omitting it.
- Several Cursor rules are generic templates written for other landscapes (ECS, Lattice, ALB, DynamoDB lock table, a root `terragrunt.hcl`, `run-all`). Where they conflict with this repo, the files here win.
