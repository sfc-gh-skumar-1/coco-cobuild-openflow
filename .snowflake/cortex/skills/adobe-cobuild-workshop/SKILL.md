---
name: adobe-cobuild-workshop
description: "Guided, interactive walkthrough of the Adobe x Snowflake Openflow co-build workshop (Aurora MySQL -> Openflow CDC -> Snowflake). Use whenever the user says 'start the co-build', 'workshop', 'walk me through', 'next module', 'Module 2/3/4/5', 'baseline the POC', 'connector as code', 'onboard pod', or wants step-by-step prompts for turning a UI-built Openflow MySQL connector into SQL/CLI code and a reusable pod-onboarding skill."
---

# Adobe Openflow Co-Build Workshop (guided)

Facilitates the runbook modules in order. For every module: ask the questions, show the
**prompt to paste**, run or help run it, then confirm the "done when" check before moving on.
The customer drives; you pair. Keep explanations short.

## Ground rules (explain once at the start)
- All paths are relative to the repo root (the opened project folder). Pod config lives in
  `pods/<pod>/` (`config.json`, driver JAR, `pod.yaml`); rendered files go to `build/<pod>/`. Create
  `pods/` if it doesn't exist; don't put pod files anywhere else.
- **Every step ends with a "Prompt to paste"**: show the next prompt as a quoted block, so the
  customer always knows exactly what to type next.
- Work only with the customer's own role. If something fails on privileges, **do not work
  around it** (no ACCOUNTADMIN, no alternate roles). Record it in `docs/workshop-log.md` as a
  missing prerequisite — that finding is valuable.
- Never write secret values into files, prompts, or chat. Secrets are referenced by name
  (`SECRET_REFERENCE`). If a value is needed, the customer runs that statement themselves.
- Never alter connectors that are not part of the pod being worked on.
- Config upload/download (PUT/GET on `snow://openflow_connector/...`) needs the `snow` CLI; it
  does not work in Snowsight.

## Step 0: Session setup

**Ask** (use `ask_user_question`, one call, up to 4 questions):
1. Snowflake connection name for the `snow` CLI (default: `cobuild`)
2. Openflow database.schema (default: `OPENFLOW.OPENFLOW`)
3. Which module to start at: 2 (default) / 3 / 4 / 5
4. Object name prefix for everything created today (default: `COBUILD_`; lab reset relies on it)

Then verify, and stop if either fails:
```bash
snow connection test -c <CONN>
snow sql -c <CONN> -q "SHOW OPENFLOW CONNECTORS IN SCHEMA <OF_DB>.<OF_SCHEMA>"
```
Create `docs/workshop-log.md` with the answers (no secrets). Append to it after each module.

---

## Module 2: Environment walkthrough → `docs/poc-baseline.md`

**Ask:** name of the POC connector (`<POC_CONNECTOR>`), and whether the connector/runtime is
currently running (if stopped, it's fine for inventory — do not start it without asking).

**Prompt to paste:**
> Using the openflow skill, inventory our Openflow deployment, runtime, and connectors in
> `<OF_DB>.<OF_SCHEMA>`, and summarize how `<POC_CONNECTOR>` is configured: source endpoint,
> CDC user, secret name, included schemas/table pattern, destination database, schema
> strategy, warehouse, merge schedule, runtime execute-as role, and external access integrations.

Useful SQL if doing it directly (read-only: run it yourself, don't ask the user how to run it):
```sql
SHOW OPENFLOW RUNTIMES IN SCHEMA <OF_DB>.<OF_SCHEMA>;
SHOW OPENFLOW CONNECTORS IN SCHEMA <OF_DB>.<OF_SCHEMA>;
SHOW OPENFLOW CONNECTOR DEFINITIONS LIKE '%MYSQL%';
```
Write the result to `docs/poc-baseline.md` (sections: Source, Network/DCP, Snowflake objects,
Open questions).

**✋ Checkpoint:** show the baseline and ask "Does this reflect the POC? (Yes / Edit)". Loop until Yes.

---

## Module 3: Connector as code (one pod)

### 3.1 Capture config
`SHOW OPENFLOW CONNECTORS LIKE '<POC_CONNECTOR>'` → read `default_version_location_uri`
(e.g. `.../versions/version$1/`). Download from that **resolved** path — `versions/LAST/`
with `--recursive` fails in snow CLI 3.x ("not in the subpath of versions/LAST"):
```bash
snow stage copy 'snow://openflow_connector/<OF_DB>.<OF_SCHEMA>.<POC_CONNECTOR>/versions/version$N/' ./pods/pod01/ --recursive -c <CONN>
```
Expect `config.json` + the JDBC driver JAR (e.g. `mariadb-java-client-*.jar`).

### 3.2 Template it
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

### 3.3 Deploy with code
**Prompt to paste:**
> Walk me through what each lifecycle step in the `adobe-openflow-pod-onboard` skill's
> `deploy_pod.sh` does, then dry-run it for pod01.

The deploy code already ships in this repo under the skill folder, so don't copy it: the script
finds `render_config.py` and the template relative to its own location, and a copy elsewhere breaks.
Below, `<DEPLOY>` = `.snowflake/cortex/skills/adobe-openflow-pod-onboard/scripts/deploy_pod.sh`.

Explain the two paths the script picks automatically:
- **New connector:** `CREATE ... FROM DEFINITION` → wait stable → PUT jar + config → `COMMIT` → wait → `START`
- **Existing connector:** `ADD LIVE VERSION FROM LAST` → wait stable → PUT → `COMMIT` → wait → `START`
- Abort an uncommitted change: `ALTER OPENFLOW CONNECTOR <name> ABORT;`

### 3.4 Prove it
**Ask:** "Which change should we make to pod01 via code?" Suggest: merge CRON
`0 0/1 * * * ?` → `0 0/5 * * * ?`. Edit `pods/pod01/pod.yaml`, then:
```bash
bash <DEPLOY> pods/pod01/pod.yaml --dry-run   # review SQL
bash <DEPLOY> pods/pod01/pod.yaml             # apply
```
**✋ Approval gate** before the real run (it changes a live connector). Done when status is RUNNING
and the downloaded live config shows the new CRON.

### 3.5 Git (optional)
**Ask** whether a repo is available. If yes, commit `pods/`, `scripts/`, `docs/` (never `build/`
or JARs if policy forbids binaries — ask). CI/CD/Terraform wiring is out of scope; note it as a follow-up.

---

## Module 4: Skill for multiple pods (onboard pod #2)

**Ask:** "Use the starter `adobe-openflow-pod-onboard` skill as-is, or adapt it first?"
- Adapt → **Prompt to paste:**
  > Using the skill-development skill, adapt `adobe-openflow-pod-onboard` to our environment:
  > defaults for `<OF_DB>.<OF_SCHEMA>`, runtime `<RUNTIME>`, connection `<CONN>`, prefix
  > `<PREFIX>`, and our naming for secrets and destination databases. Keep its questions,
  > pre-flight checks and rules.

Then **Prompt to paste** to onboard:
> $adobe-openflow-pod-onboard onboard pod02

The onboarding skill asks for its own inputs (endpoint, schemas, secret, etc.). Done when the
pod02 connector is RUNNING and its tenant schemas/tables appear in the destination database.

---

## Module 5: Architecture & sizing

Facilitate, don't decide. **Ask** for (or read from `docs/poc-baseline.md`): number of pods/tenants,
tables per tenant, peak change rate, freshness SLA, regions/network zones. Then walk the topics:
unit of deployment (connector per pod vs per tenant), connectors per runtime / when to add
runtimes, DCP agent placement & HA, tenant isolation (DB vs schema, role per tenant), merge CRON vs
SLA and warehouse sizing, secret-per-pod + rotation (rotation = `ADD LIVE VERSION FROM LAST` +
`COMMIT`, not a restart), failover (cluster writer endpoint). Record in `docs/architecture-baseline.md`,
clearly labeled "starting point — validate with your own testing".

## Module 6: Next steps
Summarize in `docs/workshop-log.md`: artifacts kept, privilege gaps found, pod #3 procedure
(pre-flight → skill → verify), follow-ups (CI/CD session, sizing validation, Debezium cutover).

## Stopping Points
- Step 0 answers; Module 2 baseline approval; Module 3.4 approval before changing a live connector;
  Module 4 adapt-or-use choice; any privilege failure (log it, ask how to proceed).

## Output
`docs/poc-baseline.md`, `pods/<pod>/pod.yaml`, `docs/architecture-baseline.md`,
`docs/workshop-log.md`, and an onboarded pod #2.
