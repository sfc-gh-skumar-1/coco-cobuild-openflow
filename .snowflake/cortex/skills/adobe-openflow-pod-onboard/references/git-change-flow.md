# Git change flow: every pod change goes branch → PR (CI) → review → merge (CD) → deploy → verify

Used for any change to `pods/<pod>/pod.yaml`: a new pod, a config change (e.g. merge CRON), or a
re-deploy after a secret rotation. **Why:** the connector's config is code. Changing it straight
from a local edit skips review, leaves no record of who changed what, and makes Git disagree with
what is running. `deploy_pod.sh` enforces this: a real deploy refuses to run unless you are on a
clean `main` that matches `origin/main` and `pod.yaml` is committed.

Tell the user which step they are on (e.g. "Step 3 of 7: PR check") so they always know where
they are. `<DEPLOY>` = `.snowflake/cortex/skills/adobe-openflow-pod-onboard/scripts/deploy_pod.sh`.

## 1. Branch
```bash
git checkout main && git pull
git checkout -b pod/<pod>-<short-change>      # e.g. pod/pod01-merge-5min, pod/pod02-onboard
```

## 2. Change and preview locally
Edit `pods/<pod>/pod.yaml` (or create it for a new pod). Then preview:
```bash
bash <DEPLOY> pods/<pod>/pod.yaml --dry-run
```
Show the user the SQL plan. Nothing is executed.

## 3. Commit, push, open the PR (CI starts)
```bash
git add pods/<pod>/pod.yaml            # never build/, JARs, or anything with a secret value
git commit -m "<pod>: <what changed and why>"
git push -u origin HEAD
gh pr create --fill --base main
```
If `gh` isn't available, give the user the compare URL printed by `git push` to open the PR in the browser.

## 4. Wait for the PR check
```bash
gh pr checks --watch
```
The `pod-ci` check validates `pod.yaml`, renders the config, blocks secret values, and writes the
**config diff, tenant SQL and deploy plan** to the job summary. If it fails, fix on the branch,
push again, and repeat this step (stop after 3 failed attempts and show the error).

## 5. ✋ Review and approval
**Ask** the user (do not skip, even in practice):
> The PR check passed. A reviewer needs to approve the PR: open it with `gh pr view --web`, check the
> config diff and deploy plan in the check summary. Has it been approved? (Approved / Changes requested)

- **Changes requested** → go back to step 2 on the same branch.
- **Approved** → continue. GitHub doesn't allow approving your own PR; if the repo has no
  required reviewer (practice), the user confirms the review happened and merges as admin.

## 6. Merge (CD)
```bash
gh pr merge --squash --delete-branch
git checkout main && git pull
```

## 7. Deploy from main and verify
```bash
bash <DEPLOY> pods/<pod>/pod.yaml       # refuses if main isn't clean and current
```
Then confirm:
- `SHOW OPENFLOW CONNECTORS LIKE '<connector_name>' IN SCHEMA <OF_DB>.<OF_SCHEMA>` → **RUNNING**
- The live config matches: copy `versions/<default_version_name>/config.json` down to a temp folder
  and compare it with `build/<pod>/config.json` (expect IDENTICAL).
- New pod: tenant schemas/tables appear in the destination database.

Report: PR link, merged commit, connector status, live config check.

## In a real pipeline
Steps 4–6 already run in GitHub. Step 7 moves into the pipeline when it has a runner that can reach
Snowflake (a self-hosted runner in the customer network, using a service user with OIDC or key pair).
Until then, the operator runs step 7 from `main` as above.
