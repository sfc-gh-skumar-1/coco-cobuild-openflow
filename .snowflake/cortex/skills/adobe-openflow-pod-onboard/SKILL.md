---
name: adobe-openflow-pod-onboard
description: "Onboard a new tenant/pod (Aurora MySQL 8.0 cluster or schema set) onto Openflow MySQL CDC into Snowflake from a prompt: pre-flight checks, pod.yaml, tenant Snowflake objects, connector deploy via SQL/snow CLI, and verification. Use for 'onboard pod', 'add tenant', 'new pod02/pod03', 'deploy connector for pod', 'update pod connector config', 'rotate pod secret', or 'remove pod connector'. Asks for every input it needs."
---

# Openflow MySQL CDC: Pod Onboarding (MVP)

Deploys one connector per pod using the code in this skill's `scripts/` and `assets/`.
`<SKILL_DIR>` = directory of this file.

## Rules (and why)
- **File locations are fixed, relative to the repo root (the opened project folder):**
  `pods/<pod>/pod.yaml` (+ the driver JAR in `pods/pod01/`), rendered output in `build/<pod>/`.
  `deploy_pod.sh` looks for the JAR next to `pod.yaml` and in `pods/pod01/`, and `build/` is
  gitignored, so files written anywhere else break the deploy or get committed by mistake.
- **Secrets by reference only.** Values never go in files, chat, or command lines that get logged;
  the user runs the `CREATE SECRET` statement themselves. Config uses `SECRET_REFERENCE`.
- **Touch only this pod's connector** (`<PREFIX><POD>_MYSQL_CDC`). Other connectors may be live
  production pods or someone else's work.
- **No privilege workarounds.** If a statement fails on privileges, stop and report the missing grant.
- **Every connector change goes through Git** (branch → PR with the `pod-ci` check → review →
  merge → deploy from `main` → verify). **Load** `references/git-change-flow.md` whenever a
  `pod.yaml` is created or changed. The deploy script refuses a real deploy from a branch or an
  uncommitted `pod.yaml`, so Git always matches what is running.

## Lifecycle at a glance
```
pre-flight → write pods/<pod>/pod.yaml on a branch → dry run → PR (CI check) → ✋ review
  → merge to main → tenant SQL + deploy from main → verify RUNNING + live config + tables
```

## Step 1: Intent
**Ask:** Onboard new pod / Update existing pod config / Rotate pod secret / Remove pod.
- Update → Git change flow step 1 (branch), edit `pods/<pod>/pod.yaml` per the user's change, then
  continue the flow from step 2. Skip Steps 2–4 below.
- Rotate → user updates the secret value; then re-deploy from `main` (Git flow step 7: deploy does
  `ADD LIVE VERSION FROM LAST` + `COMMIT`; a plain restart fails with START_FAILED). No PR is needed
  because `pod.yaml` doesn't change; record the rotation in `docs/workshop-log.md`.
- Remove → Step R.

## Step 2: Gather inputs
If `pods/pod01/pod.yaml` exists, read it and offer its values as defaults. **Ask** with
`ask_user_question` (max 4 per call, two calls):

Call A: pod id (e.g. `pod02`) · Aurora endpoint (cluster **writer** endpoint, host only) + port (3306) ·
source schemas to include (comma list, e.g. `tenant_101,tenant_102`) · CDC user.

Call B: secret FQN (e.g. `<SECRET_DB>.<SECRET_SCHEMA>.POD02_MYSQL_CDC_PWD`) and whether it exists ·
destination database (default `<PREFIX><POD>_DB`) · warehouse · merge CRON (default `0 0/1 * * * ?`).

Environment defaults (confirm once): connection, `<OF_DB>.<OF_SCHEMA>`, runtime, prefix, region.

## Step 3: Pre-flight (report as a ✅/❌ table)
1. **Connector name free / owned:** `SHOW OPENFLOW CONNECTORS LIKE '<NAME>' IN SCHEMA ...`.
   Exists and not owned by current role → stop.
2. **Runtime** exists, ACTIVE (else ask before `RESUME`), note `execute_as_role` and
   `external_access_integrations`.
3. **DCP network rule lists the exact hostname used.** For each EAI on the runtime:
   `DESCRIBE INTEGRATION <eai>` → `ALLOWED_NETWORK_RULES` → `DESCRIBE NETWORK RULE <rule>` → check
   `VALUE_LIST` contains `<endpoint>:<port>`. Missing → START_FAILED later; the fix needs an admin.
   If the role cannot describe these, mark ⚠️ "unverified" and tell the user to confirm.
4. **Secret** exists (`DESCRIBE SECRET`) and runtime role has READ (`SHOW GRANTS ON SECRET`).
   New secrets get READ plus USAGE on their database/schema from the tenant SQL.
4b. **Warehouse:** `SHOW GRANTS ON WAREHOUSE <wh>` shows USAGE for the runtime role. The pod role
   usually can't grant this (admin-owned), so if it's missing it's an admin fix, not a skill step.
5. **Source binlog** (Snowflake cannot query MySQL directly). Give the user this to run on Aurora
   and paste back the output:
   ```sql
   SHOW VARIABLES WHERE Variable_name IN ('binlog_format','binlog_row_image','binlog_row_metadata',
     'gtid_mode','enforce_gtid_consistency','log_bin');
   CALL mysql.rds_show_configuration;           -- binlog retention hours (want >= 24)
   SHOW GRANTS FOR '<cdc_user>'@'%';            -- REPLICATION SLAVE, REPLICATION CLIENT, SELECT
   ```
   Required: `ROW`, `FULL`, `FULL`, GTID `ON`.

**✋ Stop** if any ❌. Show the fix and who owns it. Continue only when the user says so.

## Step 4: Generate files on a branch
1. Git change flow step 1: `git checkout main && git pull && git checkout -b pod/<pod>-onboard`.
2. Write `pods/<pod>/pod.yaml` from `<SKILL_DIR>/assets/pod.example.yaml` with the inputs.
3. Render: `python3 <SKILL_DIR>/scripts/render_config.py pods/<pod>/pod.yaml build/<pod>/config.json --sql <SKILL_DIR>/assets/tenant_objects.sql.tmpl build/<pod>/tenant_objects.sql`
4. Show both. If the secret doesn't exist, show the `CREATE SECRET` statement with
   `SECRET_STRING = '<paste-from-vault>'` and **ask the user to run it themselves**.
5. Continue the Git change flow steps 2–6: dry run → PR → `pod-ci` check → ✋ review → merge.

## Step 5: Deploy from main
After the merge (`git checkout main && git pull`), **✋ approval gate:**
"Create tenant objects and deploy connector `<NAME>` from main? (Yes/No)"
```bash
snow sql -c <CONN> -f build/<pod>/tenant_objects.sql
bash <SKILL_DIR>/scripts/deploy_pod.sh pods/<pod>/pod.yaml
```
The script handles the known ordering traps: waits for stable **before** PUT (else "Live version
cannot be modified"); PUTs to the `versions/live/` directory (JAR + config.json); new connectors are
Draft → no `ADD LIVE VERSION`. If a step fails after `ADD LIVE VERSION`, offer `ABORT`.
JDBC driver JAR: the script looks in `pods/<pod>/` then `pods/pod01/` — ask the user if none found.

## Step 6: Verify
- `SHOW OPENFLOW CONNECTORS LIKE '<NAME>'` → RUNNING. START_FAILED → recheck pre-flight 3 & 4 first.
- Live config matches `build/<pod>/config.json` (Git change flow step 7).
- After a few minutes: `SHOW SCHEMAS IN DATABASE <dest_db>`; `SHOW TABLES IN SCHEMA <dest_db>.<tenant>`;
  sample `SELECT COUNT(*)` on one table. Snapshot of large tables takes time — report progress, don't loop forever
  (check at most 5 times, ~1 min apart, then hand back).

## Step R: Remove pod (destructive — confirm by typing the connector name)
`STOP` → wait STOPPED → `TERMINATE` → wait until status is no longer TERMINATING → `DROP OPENFLOW CONNECTOR`.
Ask separately before dropping the destination database or secret. Then remove `pods/<pod>/`
through a PR so Git matches what is running.

## Output
`pods/<pod>/pod.yaml` merged to `main` via PR, `build/<pod>/config.json`, `build/<pod>/tenant_objects.sql`, a RUNNING
connector, and a ✅/❌ summary (with the PR link) appended to `docs/workshop-log.md`.
