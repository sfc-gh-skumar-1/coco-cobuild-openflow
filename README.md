# Openflow Co-Build: MySQL CDC pod onboarding as code

Cortex Code (CoCo) skills and code to turn a UI-built **Aurora MySQL 8.0 → Openflow (DCP) → Snowflake**
connector into a repeatable, prompt-driven way to onboard tenants/pods.

| Skill | What it does |
|---|---|
| `adobe-cobuild-workshop` | Guided walkthrough of the workshop (Modules 2–6). It asks the questions at each step, hands you the prompt to paste, and checks the "done when" for each module. |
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

2. Ask your admin to confirm that your role has the following. If something is missing, we write it down during
   the session instead of working around it.

   | Need | Why |
   |---|---|
   | `USAGE` on the Openflow database/schema, `CREATE OPENFLOW CONNECTOR` on the schema | Deploy connectors as code |
   | `USAGE`, `OPERATE`, `MONITOR` on the Openflow runtime | Start, stop and wait on connectors |
   | `CREATE DATABASE` (or an existing destination DB per pod) | Tenant destination databases |
   | `CREATE SECRET` in a secrets schema, and the ability to grant `READ` on it to the runtime's execute-as role | One secret per pod |
   | `USAGE` on a warehouse | Merge tasks and queries |
   | Network access from Snowflake to your machine's region (VPN or network policy, if your account uses one) | Logging in from CoCo and `snow` |

   Check what you can see:
   ```sql
   SHOW OPENFLOW RUNTIMES IN SCHEMA <OF_DB>.<OF_SCHEMA>;
   SHOW OPENFLOW CONNECTORS IN SCHEMA <OF_DB>.<OF_SCHEMA>;
   ```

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
The skill asks for your connection, Openflow schema and starting module, then walks you through each module with the
prompt to paste.

## Prompt sheet
| Module | Prompt |
|---|---|
| 2 Baseline | `Using the openflow skill, inventory our Openflow deployment, runtime, and connectors, and summarize how the MySQL connector is configured.` |
| 3.1 Capture | `Download the live config of <POC_CONNECTOR> into pods/pod01/ using the snow CLI.` |
| 3.2 Template | `Turn pods/pod01/config.json into a reusable template and put pod01's values in pods/pod01/pod.yaml. Secrets must use SECRET_REFERENCE. Render it and prove it matches the original.` |
| 3.3 Deploy | `Walk me through what each lifecycle step in the adobe-openflow-pod-onboard skill's deploy_pod.sh does, then dry-run it for pod01.` |
| 3.4 Prove | `Change pod01's merge schedule to every 5 minutes through the script, not the UI, and confirm it's back to RUNNING.` |
| 4 Adapt | `Using the skill-development skill, adapt adobe-openflow-pod-onboard to our environment.` |
| 4 Onboard | `$adobe-openflow-pod-onboard onboard pod02` |
| 5 Sizing | `Walk us through the architecture and sizing topics for scaling to N pods and write docs/architecture-baseline.md.` |

## Layout
```
.snowflake/cortex/skills/adobe-cobuild-workshop/SKILL.md
.snowflake/cortex/skills/adobe-openflow-pod-onboard/
  SKILL.md
  assets/config.template.json      # Openflow MySQL CDC config with {{placeholders}}
  assets/pod.example.yaml          # one flat file per pod, with no secret values
  assets/tenant_objects.sql.tmpl   # destination DB + grants (the secret is created by the operator)
  scripts/render_config.py         # pod.yaml -> config.json / SQL (no extra Python dependencies)
  scripts/deploy_pod.sh            # create-or-update lifecycle, with --dry-run
```

## Deploy lifecycle (what `deploy_pod.sh` runs)
- **New connector:** `CREATE OPENFLOW CONNECTOR ... FROM DEFINITION` → wait stable → PUT JAR + `config.json` to `versions/live/` → `COMMIT` → wait → `START`
- **Existing connector:** `ADD LIVE VERSION FROM LAST` → wait stable → PUT → `COMMIT` → wait → `START`
- Discard an uncommitted change with `ALTER OPENFLOW CONNECTOR <name> ABORT;`

## Known gotchas (the skills already handle these)
- Run PUT only after the connector is stable. Otherwise you get "Live version cannot be modified".
- PUT to the `versions/live/` directory, not to the file.
- `snow stage copy .../versions/LAST/ --recursive` fails. Copy from the resolved `versions/version$N/` path instead (shown in `default_version_location_uri`).
- The DCP network rule must list the exact hostname in the JDBC URL. If it doesn't, the connector ends up in START_FAILED.
- After rotating a secret, run `ADD LIVE VERSION FROM LAST` + `COMMIT`. A plain restart gives START_FAILED.
- To remove a connector: `STOP` → `TERMINATE` → wait until it's no longer TERMINATING → `DROP`.
- GET/PUT on connector config needs the `snow` CLI or a driver. It doesn't work in Snowsight.

The architecture and sizing guidance here is a starting point. Validate it with your own testing as you scale.
