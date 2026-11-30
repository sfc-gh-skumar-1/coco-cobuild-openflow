# Openflow Co-Build: MySQL CDC pod onboarding as code

Cortex Code (CoCo) skills and code to turn a UI-built **Aurora MySQL 8.0 → Openflow (DCP) → Snowflake**
connector into a repeatable, prompt-driven way to onboard tenants/pods.

| Skill | What it does |
|---|---|
| `adobe-cobuild-workshop` | Guided walkthrough of the workshop (Modules 2–6). It asks the questions at each step, hands you the prompt to paste, and checks the "done when" for each module. |
| `adobe-openflow-pod-onboard` | MVP onboarding skill. It asks for the pod inputs, runs pre-flight checks, generates `pod.yaml` and the tenant SQL, deploys the connector with code, and verifies it. It also handles updates, secret rotation and removal. |

## Install
```bash
git clone https://github.com/sfc-gh-skumar-1/coco-cobuild-openflow.git
cp -R coco-cobuild-openflow/skills/* ~/.snowflake/cortex/skills/
# or: cortex skill add sfc-gh-skumar-1/coco-cobuild-openflow
```
Prerequisites: Snowflake CLI (`snow`) 3.x with a working connection (`snow connection test -c <conn>`), Python 3, a role that can create Openflow connectors in your Openflow schema.

## Start the workshop
In CoCo, connected to your account, open an empty folder (your repo) and type:
```
$adobe-cobuild-workshop start the co-build
```

## Prompt sheet
| Module | Prompt |
|---|---|
| 2 Baseline | `Using the openflow skill, inventory our Openflow deployment, runtime, and connectors, and summarize how the MySQL connector is configured.` |
| 3.1 Capture | `Download the live config of <POC_CONNECTOR> into pods/pod01/ using the snow CLI.` |
| 3.2 Template | `Turn pods/pod01/config.json into a reusable template and put pod01's values in pods/pod01/pod.yaml. Secrets must use SECRET_REFERENCE. Render it and prove it matches the original.` |
| 3.3 Deploy | `Copy deploy_pod.sh into scripts/ and walk me through each lifecycle step, then dry-run it for pod01.` |
| 3.4 Prove | `Change pod01's merge schedule to every 5 minutes through the script, not the UI, and confirm it's back to RUNNING.` |
| 4 Adapt | `Using the skill-development skill, adapt adobe-openflow-pod-onboard to our environment.` |
| 4 Onboard | `$adobe-openflow-pod-onboard onboard pod02` |
| 5 Sizing | `Walk us through the architecture and sizing topics for scaling to N pods and write docs/architecture-baseline.md.` |

## Layout
```
skills/adobe-cobuild-workshop/SKILL.md
skills/adobe-openflow-pod-onboard/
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
