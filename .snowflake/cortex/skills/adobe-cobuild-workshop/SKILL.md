---
name: adobe-cobuild-workshop
description: "Guided, interactive walkthrough of the Adobe x Snowflake Openflow co-build workshop (Aurora MySQL -> Openflow CDC -> Snowflake), organized in Acts 1-6. Use whenever the user says 'start the co-build', 'workshop', 'walk me through', 'next act', 'Act 1/2/3/4/5/6', 'Module 2/3/4/5', 'baseline the POC', 'connector as code', 'ship a change through Git', 'PR for pod', 'onboard pod', or wants step-by-step prompts for turning a UI-built Openflow MySQL connector into reviewed, Git-managed code and a reusable pod-onboarding skill."
---

# Adobe Openflow Co-Build Workshop (guided)

Runs the workshop as six Acts, in order. For every Act: ask the questions, run or help run each
step, check its "done when", then end with the **Prompt to paste** for what comes next.
The customer drives; you pair. Keep explanations short.

| Act | Title | Runbook module |
|---|---|---|
| 1 | Know what you have | 2: Environment walkthrough |
| 2 | Capture it as code | 3.1–3.2 |
| 3 | Ship a change through Git | 3.3–3.5 (PR → CI → review → merge → deploy) |
| 4 | Onboard the next pod | 4 |
| 5 | Plan for scale | 5: Architecture & sizing |
| 6 | Wrap up | 6: Next steps |

## Ground rules (explain once at the start)
- All paths are relative to the repo root (the opened project folder). Pod config lives in
  `pods/<pod>/` (`config.json`, driver JAR, `pod.yaml`); rendered files go to `build/<pod>/`. Create
  `pods/` if it doesn't exist; don't put pod files anywhere else.
- **Every step ends with a "Prompt to paste"**: show the next prompt as a quoted block, so the
  customer always knows exactly what to type next.
- **Read-only steps (SHOW/DESCRIBE/downloads) you run yourself** without asking how to run them.
  Anything that changes a connector goes through an approval gate.
- **Every connector change goes through Git**: branch → PR (CI check) → review → merge → deploy
  from `main` → verify. Never edit `pod.yaml` and deploy directly; the deploy script refuses to.
  The full procedure is in `adobe-openflow-pod-onboard/references/git-change-flow.md`.
- Work only with the customer's own role. If something fails on privileges, **do not work
  around it** (no ACCOUNTADMIN, no alternate roles). Record it in `docs/workshop-log.md` as a
  missing prerequisite — that finding is valuable.
- Never write secret values into files, prompts, or chat. Secrets are referenced by name
  (`SECRET_REFERENCE`). If a value is needed, the customer runs that statement themselves.
- Never alter connectors that are not part of the pod being worked on.
- Config upload/download (PUT/GET on `snow://openflow_connector/...`) needs the `snow` CLI; it
  does not work in Snowsight.

## Act 0: Session setup

**Ask** (use `ask_user_question`, one call, up to 4 questions):
1. Snowflake connection name for the `snow` CLI (default: `cobuild`)
2. Openflow database.schema (default: `OPENFLOW.OPENFLOW`)
3. Which Act to start at: 1 (default) / 2 / 3 / 4 / 5
4. Object name prefix for everything created today (default: `COBUILD_`; lab reset relies on it)

Then verify, and stop if any fails:
```bash
snow connection test -c <CONN>
snow sql -c <CONN> -q "SHOW OPENFLOW CONNECTORS IN SCHEMA <OF_DB>.<OF_SCHEMA>"
git remote -v && gh auth status      # Act 3 needs a GitHub remote; gh is optional (browser works too)
```
Create `docs/workshop-log.md` with the answers (no secrets). Append to it after each Act.

**Prompt to paste:**
> Start Act 1: inventory our Openflow environment.

---

## Act 1: Know what you have → `docs/poc-baseline.md`

**Ask:** name of the POC connector (`<POC_CONNECTOR>`), and whether the connector/runtime is
currently running (if stopped, it's fine for inventory — do not start it without asking).

**Prompt to paste:**
> Using the openflow skill, inventory our Openflow deployment, runtime, and connectors in
> `<OF_DB>.<OF_SCHEMA>`, and summarize how `<POC_CONNECTOR>` is configured: source endpoint,
> CDC user, secret name, included schemas/table pattern, destination database, schema
> strategy, warehouse, merge schedule, runtime execute-as role, and external access integrations.

SQL to run yourself:
```sql
SHOW OPENFLOW RUNTIMES IN SCHEMA <OF_DB>.<OF_SCHEMA>;
SHOW OPENFLOW CONNECTORS IN SCHEMA <OF_DB>.<OF_SCHEMA>;
SHOW OPENFLOW CONNECTOR DEFINITIONS LIKE '%MYSQL%';
```
Write the result to `docs/poc-baseline.md` (sections: Source, Network/DCP, Snowflake objects,
Open questions).

**✋ Checkpoint:** show the baseline and ask "Does this reflect the POC? (Yes / Edit)". Loop until Yes.

**Prompt to paste:**
> Start Act 2: capture pod01's connector config as code.

---

## Act 2: Capture it as code

### 2.1 Download the live config
`SHOW OPENFLOW CONNECTORS LIKE '<POC_CONNECTOR>'` → read `default_version_location_uri`
(e.g. `.../versions/version$1/`). Download from that **resolved** path — `versions/LAST/`
with `--recursive` fails in snow CLI 3.x ("not in the subpath of versions/LAST"):
```bash
snow stage copy 'snow://openflow_connector/<OF_DB>.<OF_SCHEMA>.<POC_CONNECTOR>/versions/version$N/' ./pods/pod01/ --recursive -c <CONN>
```
Expect `config.json` + the JDBC driver JAR (e.g. `mariadb-java-client-*.jar`).

### 2.2 Template it
**Prompt to paste:**
> Turn `pods/pod01/config.json` into a reusable template using the
> `adobe-openflow-pod-onboard` skill's `assets/config.template.json` as the target shape.
> Parameterize the Aurora endpoint, port, CDC user, secret name, included schemas, destination
> database, warehouse and merge CRON. Secrets must stay `SECRET_REFERENCE`. Put pod01's values in
> `pods/pod01/pod.yaml`, then render it and diff against the original — the only allowed
> differences are formatting.

Run the diff yourself and show it:
```bash
python3 <ONBOARD_SKILL_DIR>/scripts/render_config.py pods/pod01/pod.yaml build/pod01/config.json
python3 -c "import json,sys;a,b=(json.load(open(p)) for p in sys.argv[1:]);print('IDENTICAL' if a==b else 'DIFFERENT')" pods/pod01/config.json build/pod01/config.json
```

### 2.3 Put the baseline in Git
pod01's `pod.yaml` is the starting point everything else is reviewed against, so commit it to
`main` through a PR (steps 1–6 of the Git change flow, with no config change). `build/` and JARs
are gitignored.

**Done when:** IDENTICAL, and `pods/pod01/pod.yaml` is on `main`.

**Prompt to paste:**
> Start Act 3: walk me through deploy_pod.sh, then change pod01's merge schedule through a PR.

---

## Act 3: Ship a change through Git

### 3.1 Understand the deploy
The deploy code ships in this repo under the skill folder; don't copy it (it finds
`render_config.py` and the template relative to its own location).
`<DEPLOY>` = `.snowflake/cortex/skills/adobe-openflow-pod-onboard/scripts/deploy_pod.sh`.

Explain the two paths it picks automatically, then run `bash <DEPLOY> pods/pod01/pod.yaml --dry-run`:
- **New connector:** `CREATE ... FROM DEFINITION` → wait stable → PUT jar + config → `COMMIT` → wait → `START`
- **Existing connector:** `ADD LIVE VERSION FROM LAST` → wait stable → PUT → `COMMIT` → wait → `START`
- Abort an uncommitted change: `ALTER OPENFLOW CONNECTOR <name> ABORT;`
- Modes: `--dry-run` (SQL only; read-only SHOW runs), `--offline` (no Snowflake at all; what CI runs).
  A real deploy only runs from a clean `main` that matches `origin/main`.

### 3.2 Make the change through the Git flow
**Ask:** "Which change should we make to pod01?" Suggest: merge CRON `0 0/1 * * * ?` → `0 0/5 * * * ?`.

**Load** `adobe-openflow-pod-onboard/references/git-change-flow.md` and follow all 7 steps:
branch `pod/pod01-merge-5min` → edit `pods/pod01/pod.yaml` → dry run → PR → `pod-ci` check →
✋ review/approval → merge → deploy from `main` → verify.

At step 4, show the user where to find the config diff and deploy plan in the check's job summary:
that diff is what the reviewer approves.

**✋ Approval gate** at step 5 (review) and before step 7 (it changes a live connector).

**Done when:** the PR is merged, pod01 is **RUNNING**, and the live config shows the new CRON.

**Prompt to paste:**
> Start Act 4: onboard pod02 with the adobe-openflow-pod-onboard skill.

---

## Act 4: Onboard the next pod

**Ask:** "Use the starter `adobe-openflow-pod-onboard` skill as-is, or adapt it first?"
- Adapt → **Prompt to paste:**
  > Using the skill-development skill, adapt `adobe-openflow-pod-onboard` to our environment:
  > defaults for `<OF_DB>.<OF_SCHEMA>`, runtime `<RUNTIME>`, connection `<CONN>`, prefix
  > `<PREFIX>`, and our naming for secrets and destination databases. Keep its questions,
  > pre-flight checks, Git change flow and rules.

  Skill changes go through a PR too (the `pod-ci` check runs on skill changes).

Then **Prompt to paste** to onboard:
> $adobe-openflow-pod-onboard onboard pod02

The onboarding skill asks for its own inputs and runs the same Git change flow (new
`pods/pod02/pod.yaml` via PR). Done when the pod02 PR is merged, the connector is RUNNING, and its
tenant schemas/tables appear in the destination database.

**Prompt to paste:**
> Start Act 5: walk us through architecture and sizing for scaling to N pods.

---

## Act 5: Plan for scale

Facilitate, don't decide. **Ask** for (or read from `docs/poc-baseline.md`): number of pods/tenants,
tables per tenant, peak change rate, freshness SLA, regions/network zones. Then walk the topics:
unit of deployment (connector per pod vs per tenant), connectors per runtime / when to add
runtimes, DCP agent placement & HA, tenant isolation (DB vs schema, role per tenant), merge CRON vs
SLA and warehouse sizing, secret-per-pod + rotation (rotation = `ADD LIVE VERSION FROM LAST` +
`COMMIT`, not a restart), failover (cluster writer endpoint), and moving the deploy step into the
pipeline (self-hosted runner + service user with OIDC). Record in `docs/architecture-baseline.md`,
clearly labeled "starting point — validate with your own testing".

**Prompt to paste:**
> Start Act 6: wrap up and write next steps.

## Act 6: Wrap up
Summarize in `docs/workshop-log.md`: artifacts kept, PRs merged, privilege gaps found, pod #3
procedure (pre-flight → skill → PR → merge → deploy → verify), follow-ups (CI/CD session with the
platform team, sizing validation, Debezium cutover). Commit `docs/` through a PR.

## Stopping Points
- Act 0 answers; Act 1 baseline approval; Git flow review approval and pre-deploy approval
  (Acts 2.3, 3, 4); Act 4 adapt-or-use choice; any privilege failure (log it, ask how to proceed).

## Output
`docs/poc-baseline.md`, `pods/<pod>/pod.yaml` on `main`, merged PRs for each change,
`docs/architecture-baseline.md`, `docs/workshop-log.md`, and an onboarded pod #2.
