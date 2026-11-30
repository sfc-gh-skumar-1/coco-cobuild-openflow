# Openflow Co-Build: MySQL CDC pod onboarding as code

Cortex Code (CoCo) skills and code to turn a UI-built **Aurora MySQL 8.0 → Openflow (DCP) → Snowflake**
connector into a repeatable, prompt-driven way to onboard tenants/pods.

| Skill | What it does |
|---|---|
| `adobe-cobuild-workshop` | Guided walkthrough of the workshop in six Acts. It asks the questions at each step, hands you the prompt to paste, runs every change through a PR, and checks the "done when" for each Act. |
| `adobe-openflow-pod-onboard` | MVP onboarding skill. It asks for the pod inputs, runs pre-flight checks, generates `pod.yaml` and the tenant SQL, deploys the connector with code, and verifies it. It also handles updates, secret rotation and removal. |

## What you need

- A Snowflake account with **Openflow** already deployed (a runtime plus a DCP agent that can reach Aurora), and
  the existing MySQL CDC connector from your POC.
- **Your own Snowflake user and role.** You don't need ACCOUNTADMIN. See step B for the privileges.
- **CoCo Desktop** ([download](https://www.snowflake.com/en/product/snowflake-coco/downloads/)).
- **Git**, **Python 3.9+**, and **Snowflake CLI 3.x** (`snow`) on your machine. Uploading and downloading connector
  config needs `snow`; it doesn't work in Snowsight.

## Setup

### A. Get the workshop files

1. Clone the repo. CoCo Desktop will ask for this folder when it launches.
   ```
   git clone https://github.com/sfc-gh-skumar-1/coco-cobuild-openflow.git
   ```
   (No git? Use **Code -> Download ZIP** and unzip it.)

### B. Confirm your access (with your Snowflake admin)

2. Your role needs the privileges below. If something is missing, we write it down during the session
   instead of working around it.

   | Need | Why |
   |---|---|
   | `USAGE` on the Openflow database/schema, `CREATE OPENFLOW CONNECTOR` on the schema | Deploy connectors as code |
   | `USAGE`, `OPERATE`, `MONITOR` on the Openflow runtime | Start, stop and wait on connectors |
   | `CREATE DATABASE` on the account (or an existing destination DB per pod) | Tenant destination databases |
   | A secrets schema you own (or `CREATE SECRET` on it) | One secret per pod, and granting `READ` on it to the runtime role |
   | `USAGE` on a warehouse, for you **and** the runtime's execute-as role | Merge tasks and queries |
   | *(Optional)* `USAGE` on the runtime's external access integrations | Lets the skill check the DCP network rule itself; otherwise it reports "unverified" |
   | Network access to Snowflake (VPN or network policy, if your account uses one) | Logging in from CoCo and `snow` |

   <details><summary><b>2a. Check it yourself</b> (in Snowsight or <code>snow sql</code>, with your role)</summary>

   ```sql
   SHOW GRANTS TO ROLE <YOUR_ROLE>;
   -- Look for these rows (granted_on | privilege | name):
   --   SCHEMA            | USAGE, CREATE OPENFLOW CONNECTOR | <OF_DB>.<OF_SCHEMA>
   --   OPENFLOW RUNTIME  | USAGE, OPERATE, MONITOR          | <OF_DB>.<OF_SCHEMA>.<RUNTIME>
   --   ACCOUNT           | CREATE DATABASE
   --   SCHEMA            | OWNERSHIP (or CREATE SECRET)     | <SECRET_DB>.<SECRET_SCHEMA>
   --   WAREHOUSE         | USAGE                            | <WAREHOUSE>
   SHOW OPENFLOW RUNTIMES IN SCHEMA <OF_DB>.<OF_SCHEMA>;    -- note execute_as_role and external_access_integrations
   SHOW GRANTS ON WAREHOUSE <WAREHOUSE>;                     -- the execute_as_role should have USAGE
   ```

   </details>

   <details><summary><b>2b. Anything missing? Send this to your admin</b></summary>

   Replace the `<...>` values and run it as a role that owns
   these objects (typically the Openflow admin role or ACCOUNTADMIN). Every statement can safely be re-run.
   ```sql
   -- Openflow: deploy and operate connectors
   GRANT USAGE ON DATABASE <OF_DB> TO ROLE <YOUR_ROLE>;
   GRANT USAGE ON SCHEMA <OF_DB>.<OF_SCHEMA> TO ROLE <YOUR_ROLE>;
   GRANT CREATE OPENFLOW CONNECTOR ON SCHEMA <OF_DB>.<OF_SCHEMA> TO ROLE <YOUR_ROLE>;
   GRANT USAGE, OPERATE, MONITOR ON OPENFLOW RUNTIME <OF_DB>.<OF_SCHEMA>.<RUNTIME> TO ROLE <YOUR_ROLE>;

   -- Destination databases, one per pod
   GRANT CREATE DATABASE ON ACCOUNT TO ROLE <YOUR_ROLE>;

   -- Secrets, one per pod (option A: a dedicated schema the role owns)
   CREATE DATABASE IF NOT EXISTS <SECRET_DB>;
   CREATE SCHEMA IF NOT EXISTS <SECRET_DB>.<SECRET_SCHEMA>;
   GRANT OWNERSHIP ON SCHEMA <SECRET_DB>.<SECRET_SCHEMA> TO ROLE <YOUR_ROLE> COPY CURRENT GRANTS;
   -- (option B: keep ownership, grant only what's needed)
   -- GRANT USAGE ON DATABASE <SECRET_DB> TO ROLE <YOUR_ROLE>;
   -- GRANT USAGE, CREATE SECRET ON SCHEMA <SECRET_DB>.<SECRET_SCHEMA> TO ROLE <YOUR_ROLE>;

   -- Warehouse, for you and for the runtime's execute-as role
   GRANT USAGE, OPERATE, MONITOR ON WAREHOUSE <WAREHOUSE> TO ROLE <YOUR_ROLE>;
   GRANT USAGE ON WAREHOUSE <WAREHOUSE> TO ROLE <RUNTIME_EXECUTE_AS_ROLE>;

   -- Optional: lets the pre-flight check verify the DCP network rule instead of "unverified"
   -- GRANT USAGE ON INTEGRATION <RUNTIME_EAI> TO ROLE <YOUR_ROLE>;

   GRANT ROLE <YOUR_ROLE> TO USER <YOUR_USER>;
   ```

   </details>

   The skill itself creates each pod's destination database, secret grants and connector with your role, so
   nothing else is needed from the admin per pod, **except** adding a new pod's Aurora hostname to the DCP
   network rule if it isn't there yet.

### C. Install CoCo Desktop and connect

3. **Install and launch CoCo Desktop.** When it asks for a project folder, open the repo folder you cloned in step 1.
   - Download: https://www.snowflake.com/en/product/snowflake-coco/downloads/
   - Setup/docs: https://docs.snowflake.com/en/user-guide/cortex-code/cortex-code-desktop

   Usage is billed on token consumption in your account.
4. **Add the connection.** In CoCo Desktop click **Connections** -> add a new connection with your account identifier
   (`SELECT CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME();`), your user, your usual authentication
   (SSO, key pair or PAT), and your role and warehouse. Make it the **active** connection.
5. **Set up the `snow` CLI with the same connection.** The deploy script uses it. Add an entry to
   `~/.snowflake/connections.toml` (CoCo Desktop may already have written one) and test it:
   ```bash
   snow connection test -c <your_connection>
   ```
6. **Add the workshop skills.** These are `adobe-cobuild-workshop` and `adobe-openflow-pod-onboard`.
   CoCo usually lists them automatically because they're in the opened project. If it doesn't:
   1. In CoCo Desktop, open **Agent Settings** (left sidebar) -> **Skills**.
   2. Click **+** (next to **Browse Shared**) -> **Add Local Skill**.
   3. Select the **`skills`** folder at **`coco-cobuild-openflow/.snowflake/cortex/skills`** (the folder that
      *contains* the two skill folders).
      - `.snowflake` is a hidden folder. On macOS press **Cmd+Shift+. (period)** in the picker; on Windows type the path
        into the address bar.
      - Don't pick the repo root: CoCo only looks one level down and reports *"No valid skills found"*.
   4. Search for `adobe-cobuild-workshop` in **Search skills...** and confirm it's listed.
7. **Pick the model:** the latest Claude Sonnet or Opus, or the latest GPT if Claude isn't listed.

## Start the workshop
In CoCo, type:
```
$adobe-cobuild-workshop start the co-build
```
The skill asks for your connection, Openflow schema and starting Act. At each step it shows a
**"Prompt to paste"**, the exact text to type next, and then checks that the step is done before moving on.
You don't need anything else to follow along.

| Act | Title | What you leave with |
|---|---|---|
| 1 | Know what you have | `docs/poc-baseline.md`: source, DCP, runtime, connector as built in the UI |
| 2 | Capture it as code | `pods/pod01/pod.yaml` that renders to the exact live config, committed to `main` |
| 3 | Ship a change through Git | A pod01 change made by PR → CI check → review → merge → deploy, connector RUNNING |
| 4 | Onboard the next pod | pod02 onboarded by the skill, through the same PR flow |
| 5 | Plan for scale | `docs/architecture-baseline.md` |
| 6 | Wrap up | `docs/workshop-log.md` with next steps |

## How a change flows (every pod change, every time)
```
1 branch  →  2 edit pods/<pod>/pod.yaml + --dry-run  →  3 commit, push, open PR
   →  4 pod-ci check (CI): validate, render, secret scan, config diff + deploy plan in the job summary
   →  5 reviewer approves  →  6 merge to main (CD)
   →  7 deploy_pod.sh from main  →  verify: RUNNING + live config matches + tables landing
```
- Why: the connector config is code. Review happens on the diff, Git history shows who changed
  what, and rolling back is a revert plus a redeploy.
- Enforced: `deploy_pod.sh` refuses a real deploy unless you're on a clean `main` that matches
  `origin/main` and `pod.yaml` is committed. (`ALLOW_UNREVIEWED=1` is the break-glass override.)
- CI runs on GitHub without connecting to Snowflake (`deploy_pod.sh --offline`), because the account
  only accepts logins from its own network. Step 7 runs from `main` on your machine. To move it into
  the pipeline, use a self-hosted runner in your network with a Snowflake service user (OIDC or key pair).
- The skills walk you through each step; the full procedure is in
  `.snowflake/cortex/skills/adobe-openflow-pod-onboard/references/git-change-flow.md`.

## Prompt sheet (reference only)
You **don't need this table during the workshop**: the skill gives you each prompt at the right time. Use it to:
- jump straight to one Act without running the guided flow (for example, redo Act 3 later), or
- see the whole session on one page before you start.

Each prompt works by itself in a new CoCo chat in this repo folder.

| Act | Prompt |
|---|---|
| 1 Know what you have | `Using the openflow skill, inventory our Openflow deployment, runtime, and connectors, and summarize how the MySQL connector is configured.` |
| 2 Capture it as code | `Download the live config of <POC_CONNECTOR> into pods/pod01/, turn it into pods/pod01/pod.yaml with the adobe-openflow-pod-onboard template, prove it renders identically, and commit it to main through a PR.` |
| 3 Ship a change | `Walk me through deploy_pod.sh, then change pod01's merge schedule to every 5 minutes through the Git change flow: branch, PR, CI check, review, merge, deploy from main, and confirm it's RUNNING.` |
| 4 Adapt the skill | `Using the skill-development skill, adapt adobe-openflow-pod-onboard to our environment.` |
| 4 Onboard a pod | `$adobe-openflow-pod-onboard onboard pod02` |
| 5 Plan for scale | `Walk us through the architecture and sizing topics for scaling to N pods and write docs/architecture-baseline.md.` |
| 6 Wrap up | `Summarize today's artifacts, PRs, privilege gaps and next steps in docs/workshop-log.md.` |

## Layout
```
.github/workflows/pod-ci.yml       # PR check (CI) for pods/** and skill changes
.snowflake/cortex/skills/adobe-cobuild-workshop/SKILL.md
.snowflake/cortex/skills/adobe-openflow-pod-onboard/
  SKILL.md
  references/git-change-flow.md    # branch -> PR -> CI -> review -> merge -> deploy -> verify
  assets/config.template.json      # Openflow MySQL CDC config with {{placeholders}}
  assets/pod.example.yaml          # one flat file per pod, with no secret values
  assets/tenant_objects.sql.tmpl   # destination DB + grants (the secret is created by the operator)
  scripts/render_config.py         # pod.yaml -> config.json / SQL (no extra Python dependencies)
  scripts/deploy_pod.sh            # create-or-update lifecycle: --dry-run, --offline, deploy from main
pods/<pod>/pod.yaml                # one per pod, created during the workshop
```

## Deploy lifecycle (what `deploy_pod.sh` runs)
- **New connector:** `CREATE OPENFLOW CONNECTOR ... FROM DEFINITION` → wait stable → PUT JAR + `config.json` to `versions/live/` → `COMMIT` → wait → `START`
- **Existing connector:** `ADD LIVE VERSION FROM LAST` → wait stable → PUT → `COMMIT` → wait → `START`
- Discard an uncommitted change with `ALTER OPENFLOW CONNECTOR <name> ABORT;`
- `--dry-run` prints the SQL (only a read-only SHOW runs); `--offline` needs no Snowflake (CI).

## Known gotchas (the skills already handle these)
- Run PUT only after the connector is stable. Otherwise you get "Live version cannot be modified".
- PUT to the `versions/live/` directory, not to the file.
- `snow stage copy .../versions/LAST/ --recursive` fails. Copy from the resolved `versions/version$N/` path instead (shown in `default_version_location_uri`).
- The DCP network rule must list the exact hostname in the JDBC URL. If it doesn't, the connector ends up in START_FAILED.
- After rotating a secret, run `ADD LIVE VERSION FROM LAST` + `COMMIT`. A plain restart gives START_FAILED.
- To remove a connector: `STOP` → `TERMINATE` → wait until it's no longer TERMINATING → `DROP`.
- GET/PUT on connector config needs the `snow` CLI or a driver. It doesn't work in Snowsight.

The architecture and sizing guidance here is a starting point. Validate it with your own testing as you scale.
