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

## Step 1: Intent
**Ask:** Onboard new pod / Update existing pod config / Rotate pod secret / Remove pod.
- Update → edit `pods/<pod>/pod.yaml` per the user's change, go to Step 5.
- Rotate → user updates the secret value; then run Step 5 (deploy does `ADD LIVE VERSION FROM LAST`
  + `COMMIT`; a plain restart fails with START_FAILED).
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

## Step 4: Generate files
1. Write `pods/<pod>/pod.yaml` from `<SKILL_DIR>/assets/pod.example.yaml` with the inputs.
2. Render tenant SQL: `python3 <SKILL_DIR>/scripts/render_config.py pods/<pod>/pod.yaml build/<pod>/config.json --sql <SKILL_DIR>/assets/tenant_objects.sql.tmpl build/<pod>/tenant_objects.sql`
3. Show both. If the secret doesn't exist, show the `CREATE SECRET` statement with
   `SECRET_STRING = '<paste-from-vault>'` and **ask the user to run it themselves**.

**✋ Approval gate:** "Create tenant objects and deploy connector `<NAME>`? (Yes/No/Modify)"

## Step 5: Deploy
```bash
snow sql -c <CONN> -f build/<pod>/tenant_objects.sql
bash <SKILL_DIR>/scripts/deploy_pod.sh pods/<pod>/pod.yaml --dry-run
bash <SKILL_DIR>/scripts/deploy_pod.sh pods/<pod>/pod.yaml
```
The script handles the known ordering traps: waits for stable **before** PUT (else "Live version
cannot be modified"); PUTs to the `versions/live/` directory (JAR + config.json); new connectors are
Draft → no `ADD LIVE VERSION`. If a step fails after `ADD LIVE VERSION`, offer `ABORT`.
JDBC driver JAR: the script looks in `pods/<pod>/` then `pods/pod01/` — ask the user if none found.

## Step 6: Verify
- `SHOW OPENFLOW CONNECTORS LIKE '<NAME>'` → RUNNING. START_FAILED → recheck pre-flight 3 & 4 first.
- After a few minutes: `SHOW SCHEMAS IN DATABASE <dest_db>`; `SHOW TABLES IN SCHEMA <dest_db>.<tenant>`;
  sample `SELECT COUNT(*)` on one table. Snapshot of large tables takes time — report progress, don't loop forever
  (check at most 5 times, ~1 min apart, then hand back).

## Step R: Remove pod (destructive — confirm by typing the connector name)
`STOP` → wait STOPPED → `TERMINATE` → wait until status is no longer TERMINATING → `DROP OPENFLOW CONNECTOR`.
Ask separately before dropping the destination database or secret.

## Output
`pods/<pod>/pod.yaml`, `build/<pod>/config.json`, `build/<pod>/tenant_objects.sql`, a RUNNING
connector, and a ✅/❌ summary appended to `docs/workshop-log.md`.
