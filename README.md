# cloud-lab

My personal site and the AWS infrastructure behind it, all defined as code.

```
GitHub (this repo)
  ├─ infra/bootstrap   one-time: Terraform state bucket + CodeBuild runner + deploy role   (run locally)
  ├─ infra/site        S3 bucket + CloudFront distribution for the site                    (run by CI)
  ├─ site/             the landing page                                                    (deployed by CI)
  └─ .github/          pipelines: plan on PR, apply on merge, publish site on push
```

The request path once it's live:

```
git push ──▶ GitHub Actions ──▶ CodeBuild runner (deploy role, no stored keys) ──▶ S3 (private) ◀── CloudFront ◀── visitors
```

Expected cost: roughly $0 a month. S3 storage for a few files is fractions of a cent, and a personal site stays well inside CloudFront's free monthly allowance. CodeBuild charges by the build minute, and each deploy takes only a few minutes. No load balancer, NAT gateway or servers are running.

**Why CodeBuild runners instead of GitHub OIDC?** The managed policies on new-experience projects deny creating IAM identity providers, on both the Free and Paid plans. Lifting that means activating advanced features, which can't be reversed and removes spend limits.

---

## Setup runbook

Do these once, in order. Everything runs on your Mac.

### 1. AWS project (done)

You signed up with the **new AWS experience**, so:

- There's no root user or IAM admin user to create. Your sign-in owns the project.
- Turn on MFA in **AWS Settings → Security**.
- Confirm your selected Region is **us-east-2** in **AWS Settings → View all projects → Overview → Additional Info → Region**. Everything in this repo uses it.
- If you're on the paid plan, set a **spend limit** in AWS Settings (e.g. $15/month).

### 2. Tools and credentials

The AWS Agent Toolkit setup installs the AWS CLI and signs you in with `aws login` under a profile. This runbook assumes that profile is named `cloud-lab`.

```bash
brew tap hashicorp/tap && brew install hashicorp/tap/terraform
brew install gh && gh auth login

aws login --profile cloud-lab        # browser sign-in; re-run when the session expires
aws sts get-caller-identity --profile cloud-lab
export AWS_PROFILE=cloud-lab         # Terraform and the AWS CLI now use this profile
```

If Terraform later says it can't find credentials, export them from the CLI session into your shell instead:

```bash
eval "$(aws configure export-credentials --profile cloud-lab --format env)"
```

### 3. GitHub repo

The CodeBuild webhook attaches to the repo, so the repo has to exist before bootstrap. From the repo root:

```bash
git init -b main
gh repo create cloud-lab --public --source . --remote origin   # creates the repo and adds the remote; doesn't push yet
gh api -X PUT repos/jhayes1916/cloud-lab/actions/permissions/fork-pr-contributor-approval -f approval_policy=all_external_contributors
```

The last command makes every outside contributor's workflow wait for your approval. See [Public repo safety](#public-repo-safety) for why that matters.

### 4. Bootstrap: state bucket, runner and deploy role

First create only the GitHub connection, because it needs your authorization before anything can use it:

```bash
cd infra/bootstrap
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform apply -target=aws_codeconnections_connection.github
```

Terraform warns that `-target` is for exceptional cases. That's expected here.

Then authorize the connection. This is the one step AWS doesn't allow from code:

1. In the AWS Management Console, open **Developer Tools → Settings → Connections**.
2. Select `cloud-lab-github`, then **Update pending connection**.
3. Choose **Install a new app**. On GitHub, choose **Only select repositories**, pick `cloud-lab`, and install.
4. Back in the console, choose **Connect**.

Check that it worked. This should print `AVAILABLE`:

```bash
aws codeconnections list-connections --query "Connections[?ConnectionName=='cloud-lab-github'].ConnectionStatus" --output text
```

`AVAILABLE` doesn't prove the app is installed, because a connection can also be available with the app only authorized. On GitHub, check **Settings → Applications → Installed GitHub Apps**. **AWS Connector for GitHub** must be listed there with access to `cloud-lab`. If it isn't, install it from [its app page](https://github.com/apps/aws-connector-for-github). If GitHub then sends you to an AWS page saying the connection is "not in a PENDING state", you can close it.

Now create everything else:

```bash
terraform plan                                  # read it: S3 bucket, CodeBuild project and webhook, IAM role, log group
terraform apply
```

Then move this stack's own state off your laptop and into the bucket it just created:

```bash
mv backend.tf.example backend.tf
terraform init -migrate-state -backend-config="bucket=$(terraform output -raw state_bucket)"
rm -f terraform.tfstate terraform.tfstate.backup
```

### 5. Site infrastructure (first time, locally)

```bash
cd ../site
terraform init -backend-config="bucket=$(terraform -chdir=../bootstrap output -raw state_bucket)"
terraform apply           # CloudFront takes a few minutes to finish deploying
terraform output          # site_url, site_bucket, distribution_id
```

Make the provider lock files work on both your Mac and the Linux CI runners:

```bash
for d in ../bootstrap .; do
  terraform -chdir=$d providers lock -platform=darwin_arm64 -platform=linux_amd64
done
```

### 6. Pipeline variables

From the repo root:

```bash
cd ../..
gh variable set TF_STATE_BUCKET    --body "$(terraform -chdir=infra/bootstrap output -raw state_bucket)"
gh variable set SITE_BUCKET        --body "$(terraform -chdir=infra/site output -raw site_bucket)"
gh variable set CF_DISTRIBUTION_ID --body "$(terraform -chdir=infra/site output -raw distribution_id)"
```

These are variables, not secrets. None of them grant access on their own.

### 7. Make the page yours and ship it

Edit `site/index.html` until the intro and project descriptions sound like you. Then:

```bash
git add .
git commit -m "Initial site and infrastructure"
git push -u origin main
```

Watch **Actions** on GitHub. When `deploy-site` is green, open the `site_url` output. The page shows the commit it was built from and which CloudFront edge served it.

---

## Day-to-day

**Change the site content:** edit `site/`, push to `main`. `deploy-site` uploads it and clears the cache.

**Change infrastructure:** never `terraform apply` locally again for `infra/site`.

1. `git switch -c my-change`, edit `infra/site`, push, open a pull request.
2. The `infra-site` workflow comments the plan on the PR. Read it.
3. Merge. The workflow applies the plan on `main`.

**Change the deploy role** (for example, to let CI manage ECR or Lambda later): edit `infra/bootstrap/main.tf` and apply it locally. CI is deliberately unable to change its own permissions.

**Dependabot pull requests:** these don't run `infra-site`, because the webhook only accepts your account. Merging one runs the plan and apply on `main`, so for a provider update, recreate it on your own branch first if you want to read the plan.

## Public repo safety

The runner has real AWS permissions and this repo is public, so anyone can open a pull request containing code. Three things keep that code away from the deploy role:

- The webhook only starts runners for jobs triggered by your GitHub account (`github_user_id`).
- The connection is installed on this one repo, and the role's `UseConnection` permission is limited to it.
- Outside contributors' workflows need your approval (step 3).

**Don't approve or re-run workflows on a pull request from a fork.** A run you trigger can count as yours, which could give that pull request's code a runner with the deploy role. Read the code and copy it to your own branch instead.

## Custom domain (optional, later)

1. Register a domain and create a Route 53 hosted zone for it.
2. `gh variable set DOMAIN_NAME --body "example.dev"` and open a PR. The plan adds a certificate and DNS records.

**Note:** CloudFront requires its certificate to live in us-east-1, outside your project's selected Region. AWS's published managed policies allow ACM there, but this path hasn't been tested on this project yet.

## Tearing down

```bash
cd infra/site && terraform destroy        # removes the site, empties the bucket
```

The state bucket is protected with `prevent_destroy` on purpose.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| Job stuck on `Waiting for a runner` | The webhook ignored it. Check that the `runs-on` project name matches `runner_project`, that `github_user_id` is yours, and that you triggered the run |
| `Failed to create webhook. GitHub API limit reached or permission issue` | The AWS Connector app is authorized but not installed on the repo. See step 4, then apply again |
| Bootstrap fails creating the webhook or project | The connection isn't `AVAILABLE` yet, or the GitHub repo doesn't exist. See steps 3 and 4 |
| `AccessDenied` during plan or apply | The deploy role doesn't allow that action yet. Widen it in `infra/bootstrap` and apply locally. If operations that used to work now fail, check your spend status in **AWS Settings → Billing** |
| `No valid credential sources found` locally | `aws login --profile cloud-lab` again, or use the `export-credentials` command from step 2 |
| `Error acquiring the state lock` | A run was interrupted. Confirm nothing is running, then `terraform force-unlock <ID>` |
| Old page still showing | CloudFront cache. Check that the invalidation step in `deploy-site` succeeded |
| `terraform fmt` fails in CI | Run `terraform fmt -recursive` in `infra/` and commit |
