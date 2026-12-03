# oracle_db_start_stop_task

Single orchestration point for Oracle database start/stop operations on SAP
landscapes.

This role is the consolidation of three previously separate roles:

| Source role        | What was merged                                        | Now lives in            |
| ------------------ | ------------------------------------------------------ | ----------------------- |
| `oracle_env_facts` | ORACLE_HOME / ORACLE_SID / TNS_ADMIN / `oracle_env`     | `tasks/env_facts.yml`   |
| `db_listener_ctl`  | validation, routing, listener + DB start/stop           | `tasks/main.yml`, `start.yml`, `stop.yml`, `discovery.yml` |
| `oem_blackout`     | OEM agent blackout start/stop                           | `tasks/blackout*.yml`   |

## Usage

### Database start / stop (normal mode)

```yaml
- name: "Oracle database {{ db_action | upper }}"
  hosts: "{{ target_hosts }}"
  gather_facts: true
  roles:
    - role: oracle_db_start_stop_task
      vars:
        db_action: "{{ db_action }}"      # start | stop
        manage_oem_blackout: true         # optional OEM bracketing
```

Execution order with `manage_oem_blackout: true`:

* `db_action=stop` → env discovery → **blackout START** → listener stop → `shutdown immediate`
* `db_action=start` → env discovery → listener start → `startup` (primary) or `startup mount` (+ optional redo apply on standby) → **blackout STOP**

### Blackout only (legacy `oem_blackout` invocation)

```yaml
- role: oracle_db_start_stop_task
  vars:
    blackout_action: start   # db_action deliberately not set
```

## Variables

Only `sap_sid` and `sap_db_role` (or `database_role`) come from inventory —
both already exist in the production inventory. Everything else is a role
default.

### Action and identity

| Variable | Default | Notes |
| --- | --- | --- |
| `db_action` | `status` | must be `start`/`stop`; the invalid default fails the assert loudly |
| `oracle_user` | `oracle` | owns the database and the listener |
| `oem_agent_user` | `monora` | owns the OEM agent (`emctl`) |
| `oracle_profile_path` | `/home/oracle/.profile` | sourced by the environment discovery |
| `oracle_env_facts_force` | `false` | re-run discovery even if `oracle_env` is already set |

### Database / listener

| Variable | Default | Notes |
| --- | --- | --- |
| `oracle_version` | `19` | `/etc/oratab` marker used to find `listener.ora` |
| `oracle_require_listener` | `false` | warn (default) vs fail when no listener is discovered |
| `oracle_listener_start_ok_messages` | `TNS-01106`, `already been started` | non-failures on start |
| `oracle_listener_stop_ok_messages` | `TNS-01101`, `TNS-12541`, `No listener` | non-failures on stop |
| `start_DR_recovery` | `false` | start managed recovery after mounting a standby (alias: `start_standby_recovery`) |
| `database_role` / `sap_db_role` | `primary` | inventory overrides; `standby`/`dr` → mount instead of open |

### Shutdown safety

| Variable | Default | Notes |
| --- | --- | --- |
| `oracle_stop_precheck_sessions` | `true` | report active sessions / open transactions / RMAN before shutdown |
| `oracle_stop_abort_on_active_sessions` | `false` | `true` = refuse to shut down while the DB is in use |
| `oracle_shutdown_timeout` | `1800` | hard ceiling on `shutdown immediate` (async) |
| `oracle_shutdown_verify_retries` / `_delay` | `30` / `10` | PMON-gone verification, 5 min ceiling |

### OEM blackout

| Variable | Default | Notes |
| --- | --- | --- |
| `manage_oem_blackout` | `false` | bracket the DB action with a blackout |
| `oem_agent_home` | `/oem/agent13c/agent_inst` | |
| `blackout_action` | `unset` | `start`/`stop`, required in blackout-only mode |
| `blackout_name` | `BO_{{ sap_sid }}` | node-level blackout |
| `oem_blackout_duration` | `""` | passed as `-d`; empty = indefinite. **Set this** (e.g. `08:00`) once you have confirmed the argument format with `emctl start blackout --help` — a blackout with no expiry can leave a database silently unmonitored if a run dies before the lift step |
| `oem_blackout_tolerated_stdout` | `already`, `does not exist` | benign `emctl` responses |
| `oem_blackout_fail_on_error` | `false` | an unreachable OEM agent **warns and continues** - it never aborts the database action. Set `true` to make blackout errors fatal |
| `oracle_blackout_lift_on_failure` | `false` | on failure the blackout is **left in place** and the exact `emctl` lift command is printed; a failed maintenance normally should stay suppressed while somebody investigates |

### Failure handling

| Variable | Default | Notes |
| --- | --- | --- |
| `oracle_collect_diagnostics_on_failure` | `true` | run `diagnostics.yml` from the rescue path |
| `oracle_alert_log_tail_lines` | `60` | alert-log tail captured on failure |

## Tags

`always` (validation) · `oracle_env` · `oracle_start_stop` · `oracle_startup` ·
`oracle_shutdown` · `primary` · `standby` · `recovery` · `database` ·
`oem_blackout`

## Failure behaviour

The blackout + database sequence in `tasks/main.yml` runs inside
`block/rescue/always`:

* **rescue** — `diagnostics.yml` (PMON, listener status, oratab entry, alert-log
  tail), then the blackout state and the manual lift command, then the failure
  is re-raised with context.
* **always** — an instance UP/DOWN probe and an end-state summary, whether the
  run succeeded or failed.

## Dry run (`--check`)

Read-only tasks (PMON check, listener discovery, end-state probe, environment
capture) carry `check_mode: false`, so a dry run reports the **real** state of
the host. Everything that writes is skipped.

## Handlers

None. Neither this role nor the three it replaced define any, and no
`notify`/`listen` statements existed to migrate.

## Review notes

Fixed in the production-readiness review:

1. **All discovered listeners** are started/stopped, not just the first
   (`listener_names.stdout_lines[0]` previously ignored a second listener).
2. **`failed_when: false` removed** from the listener tasks — a real error such
   as `TNS-12560` now fails instead of reporting `ok/changed`.
3. **`changed_when` requires `rc == 0`**, so a failed listener command can no
   longer be reported as *changed*.
4. **`shutdown immediate` traps SQL errors** (`whenever sqlerror exit failure`)
   and is followed by an independent PMON-absence check with retries — sqlplus
   exiting 0 is not proof the instance is down.
5. **Blackout errors are detected and surfaced** rather than swallowed by the
   old AND-ed `failed_when`. They are **non-fatal** by default
   (`oem_blackout_fail_on_error: false`): an OEM agent that is down warns
   loudly and the database action continues, because keeping the database on
   schedule matters more than suppressing monitoring - but the run no longer
   pretends the blackout succeeded.
6. **Pre-shutdown workload check** and a 30-minute ceiling on the shutdown.

Known and deliberate:

* `blackout_name` is keyed on the SID while the blackout itself is node-level.
  On a host running two SIDs, the second `emctl start blackout` is skipped by
  the idempotency check and the first SID's stop lifts the blackout for both.
  Changing the naming would orphan blackouts already named `BO_<sid>`, so it is
  documented rather than changed.
* The `oracle_env_facts` validation assert that required a non-empty
  `ORACLE_HOME` remains commented out in `env_facts.yml`; enabling it would
  start failing hosts whose `.profile` has a non-interactive guard. A
  post-discovery contract check (`oracle_sid` / `oracle_env` usable) runs
  instead.
* `python3` is required on every DB host for the environment parse.
