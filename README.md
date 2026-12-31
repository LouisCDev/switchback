# Switchback

Releases a new version of a Lambda service to a tenth of its traffic, tests it, and either promotes it or rolls it back without anyone watching.

```mermaid
flowchart LR
  P[Publish version] --> S{Smoke test}
  S -- pass --> W[Alias sends 10% to it] --> C{Canary check}
  C -- pass --> OK[Promote to 100%]
  S -- fail --> R[Roll back]
  C -- fail --> R
```

Step Functions runs the release. A small checker Lambda calls the candidate directly, then calls the `live` alias and judges only the responses the candidate served. A candidate with too few samples counts as unhealthy.

## Deploy

```sh
node --test
terraform -chdir=terraform init && terraform -chdir=terraform apply
```

For releases from GitHub, set `github_subject` in `terraform/terraform.tfvars` and the repository variables `AWS_ROLE_ARN`, `AWS_REGION` and `STATE_MACHINE_ARN`. A push that changes `app/` is then released through the canary.

## Try it

```sh
export SWITCHBACK_STATE_MACHINE_ARN=$(terraform -chdir=terraform output -raw state_machine_arn)
node src/release.mjs good-release        # Promoted
node src/release.mjs bad-release 0.6     # Rolled back
```

## Cost

Lambda and Step Functions Standard stay inside the always-free allowances at this volume. Nothing is billed by the hour.

## Limits

The checks are synthetic calls, not real user metrics, and they suit a handler that is safe to call repeatedly. Production use would add CloudWatch alarms on live traffic.
