# SAP Operations Automation — Technical Documentation

**Repository:** sap_operations  
**Organization:** Kenvue Brands LLC  
**Toolchain:** Ansible 2.18+, Python 3.11+, RHEL / SUSE for SAP  
**Last Updated:** 2026-08-16

---

## Table of Contents

1. [Architecture Overview](#1-architecture-overview)
2. [Repository Structure](#2-repository-structure)
3. [Inventories and Host Model](#3-inventories-and-host-model)
4. [Playbooks](#4-playbooks)
5. [Custom Roles](#5-custom-roles)
6. [Ansible Collections](#6-ansible-collections)
7. [Variables and Catalog](#7-variables-and-catalog)
8. [Data Flows](#8-data-flows)
9. [Dependencies](#9-dependencies)
10. [Security and Access Model](#10-security-and-access-model)
11. [Code Quality and CI/CD](#11-code-quality-and-cicd)
12. [Setup and Deployment](#12-setup-and-deployment)
13. [Key Runtime Parameters Reference](#13-key-runtime-parameters-reference)

> **August 2026 update:** Two new Oracle DB patching playbooks (`oracle_db_patching_playbook.yml`, `oracle_db_patch_rollback.yml`), two new roles (`oracle_db_patching`, `oracle_db_start_stop_task`), three new inventory platforms (`galaxy`, `consumer_latam`, expanded `stf`/`mercury`), and a new shared vars file (`vars/oracle_patching_common.yml`) were merged into the `development` branch.

---

## 1. Architecture Overview

This repository is an **enterprise-grade Ansible automation framework** for managing SAP landscapes at Kenvue Brands. It automates five primary operational domains:

- **SAP kernel upgrades** — multi-phase patching with pre/post validation, backup, and rollback awareness
- **SAP system lifecycle control** — sequenced start/stop across DB, ASCS, ERS, PAS, AAS, and Web Dispatcher tiers
- **Health and status monitoring** — pre-flight checks and process-list evaluation via `sapcontrol`
- **Oracle DB lifecycle management** — OEM blackout coordination, DB/listener control with Data Guard awareness, and standby sync validation
- **Oracle DB out-of-place patching** — Gold Image installation, CATSBP/datapatch execution, guaranteed restore points, and automated rollback to the previous Oracle home

The design follows a strict layered model:

```
┌────────────────────────────────────────────┐
│              Lifecycle Playbooks            │  (orchestrators)
│  sap_kernel_upgrade_lifecycle.yml           │
│  sap_start_stop_lifecycle.yml               │
│  ora_sap_start_stop_lifecycle.yml           │
│  oracle_db_patching_playbook.yml            │
│  oracle_db_patch_rollback.yml               │
├────────────────────────────────────────────┤
│           Atomic Operation Playbooks        │  (building blocks)
│  sap_start.yml  sap_stop.yml  sap_status.yml│
│  ora_db_healthcheck.yml                     │
├────────────────────────────────────────────┤
│              Custom Roles                   │  (./roles/)
│  cluster_maintenance  sap_kernel_upgrade    │
│  sap_start_stop       sap_status_check      │
│  db_healthcheck       oracle_db_patching    │
│  oracle_db_start_stop_task                  │
│  (db_listener_ctl / oem_blackout / oracle_env_facts — consolidated) │
├────────────────────────────────────────────┤
│              Collections                    │  (./collections/)
│  community.sap_operations (roles)           │
│  community.sap_libs (modules/plugins)       │
├────────────────────────────────────────────┤
│              Inventory Hierarchy            │  (./inventories/)
│  dev/  qa/  prod/   (per-environment hosts) │
└────────────────────────────────────────────┘
```

All playbooks are designed to be executed against a **dynamic target scope** computed at runtime from three variables: `target_platform`, `target_env`, and (optionally) `target_sid`. These resolve to a specific Ansible host group such as `sap_lama_prod_plm`. This means no hard-coded hostnames appear in playbook logic.

Cluster awareness is built in: before any stop operation, Pacemaker maintenance mode is enabled on the active cluster node; it is re-disabled after every start sequence.

---

## 2. Repository Structure

```
sap_operations/
├── playbooks/                              # Orchestrator and atomic playbooks
│   ├── sap_start_stop_lifecycle.yml        # Unified lifecycle controller (entry point)
│   ├── sap_start.yml                       # Start sequence — HANA + Oracle
│   ├── sap_stop.yml                        # Stop sequence — HANA + Oracle
│   ├── sap_status.yml                      # Status check with pre-flight
│   ├── sap_kernel_upgrade_lifecycle.yml    # Kernel upgrade orchestrator
│   ├── ora_sap_start_stop_lifecycle.yml    # Oracle full maintenance window
│   ├── ora_db_healthcheck.yml             # Oracle DB health check / Data Guard sync
│   ├── oracle_db_patching_playbook.yml    # Oracle out-of-place patching (Gold Image + CATSBP)
│   └── oracle_db_patch_rollback.yml       # Oracle patch rollback to previous ORACLE_HOME
├── roles/                                  # Custom organization-specific roles
│   ├── cluster_maintenance/               # Pacemaker maintenance mode
│   ├── sap_kernel_upgrade/                # Kernel upgrade steps
│   ├── sap_start_stop/                    # SAP component start/stop via sapcontrol
│   ├── sap_status_check/                  # sapcontrol GetProcessList evaluation
│   ├── db_healthcheck/                    # Oracle DB health + Data Guard sync
│   ├── db_listener_ctl/                   # Oracle DB + listener start/stop (superseded — see oracle_db_start_stop_task)
│   ├── oem_blackout/                      # OEM blackout management (superseded — see oracle_db_start_stop_task)
│   ├── oracle_env_facts/                  # Oracle environment facts (superseded — see oracle_db_start_stop_task)
│   ├── oracle_db_patching/                # Oracle out-of-place patch execution (Gold Image, CATSBP, datapatch, rollback)
│   └── oracle_db_start_stop_task/         # Consolidated Oracle DB start/stop (merges db_listener_ctl + oem_blackout + oracle_env_facts)
├── collections/                      # Vendored Ansible collections
│   └── ansible_collections/
│       └── community/
│           ├── sap_operations/       # Operational roles (sap_control, etc.)
│           └── sap_libs/             # SAP Ansible modules (Python plugins)
├── inventories/
│   ├── dev/
│   │   ├── hosts.yml
│   │   └── group_vars/all.yml
│   ├── qa/
│   │   └── hosts.yml
│   └── prod/
│       └── hosts.yml
├── files/
│   └── ZLVM_Prechecks.sh             # Pre-check validation script (now stored in-repo)
├── vars/
│   ├── sap_system_catalog.yml        # Master system registry
│   ├── oracle_patching_common.yml    # Shared play-level vars for Oracle patching playbooks
│   └── operations/
│       └── sap_control_functions.yml # sapcontrol function name map
├── ansible.cfg                       # Runtime configuration
├── requirements.txt                  # Python dependencies
├── requirements.yml                  # Ansible collection dependencies
└── bindep.txt                        # OS-level binary dependencies
```

---

## 3. Inventories and Host Model

### 3.1 Inventory Philosophy

Each environment has its own `hosts.yml` inventory. Hosts are organized into groups that encode four pieces of information: technology (`sap`), platform (`lama`), environment (`dev`/`qa`/`prod`), and SID. For example, all ASCS hosts for the DLM system in production belong to the group `sap_lama_prod_dlm_ascs`.

Playbooks select the target group by constructing the group name at runtime:

```yaml
# Group name constructed dynamically from runtime variables
hosts: "sap_{{ target_platform }}_{{ target_env }}_{{ target_sid }}"
```

### 3.2 Host Variables (per host)

Each host entry in the inventory carries the following variables that drive role behavior:

| Variable            | Description                                      | Example values             |
|---------------------|--------------------------------------------------|----------------------------|
| `sap_component_type`| Tier type — used to branch start/stop logic      | `nw`, `db`                 |
| `sap_host_role`     | Instance role within the tier                    | `ascs`, `ers`, `pas`, `aas`, `db`, `wd` |
| `sap_sid`           | Three-character SAP system identifier            | `DLM`, `PLM`, `BSA`        |
| `sap_system_type`   | NetWeaver stack type (NW hosts only)             | `abap`, `java`             |
| `sap_db_type`       | Database engine (DB hosts only)                  | `oracle`, `hana`           |
| `sap_db_role`       | HA role for database (DB hosts only)             | `PRIMARY`, `STANDBY`       |
| `sap_ora_listner_port` | Oracle listener port                          | `1521`                     |

### 3.3 Known Environments

**Development and QA**
- Platforms: LAMA, Galaxy, Consumer LATAM, STF, Mercury
- LAMA SIDs: DLM (ABAP/Java), BSA (ABAP)
- Galaxy SIDs: DGA (ABAP)
- Consumer LATAM SIDs: DBX (ABAP), DLX (ABAP), DAV (Web Dispatcher only)
- STF SIDs: ZDC (Web Dispatcher only)
- Hosts follow the pattern `cs<sid>.kenvue.com` (ASCS), `as<sid>NN.kenvue.com` (PAS/AAS), `db<sid>.kenvue.com` (DB)

**Production**
- Platform: LAMA
- SIDs: PLM (Java), DLM (Java)
- PLM: `csplm.kenvue.com` (ASCS), `asplm00.kenvue.com` (PAS), `asplm01.kenvue.com` (AAS)
- DLM: `csdlma.kenvue.com` (ASCS), `asdlm00a.kenvue.com` (PAS), `asdlm01a.kenvue.com` (AAS)

### 3.4 Group Variables (all environments)

```yaml
# inventories/dev/group_vars/all.yml (representative of all environments)
ansible_user: SA-JX2-ERP-SAPAWX
ansible_become: true
ansible_become_method: sudo
ansible_remote_tmp: /tmp
sap_org_environment: prod
sap_control_use_sap_system_facts: true
sap_control_cleanipc: true
sap_lifecycle_default_serial: 1
sap_lifecycle_fail_fast: true
sap_lifecycle_change_ticket_required: true
```

The `ansible_user` was updated from `devops` to the service account `SA-JX2-ERP-SAPAWX` across all environments.

---

## 4. Playbooks

### 4.1 `sap_start_stop_lifecycle.yml` — Unified Lifecycle Controller

This is the primary entry point for start and stop operations. It validates inputs, displays the computed execution scope, then delegates to either `sap_start.yml` or `sap_stop.yml` via Ansible `import_playbook`.

**Required runtime variables:**

| Variable           | Values          |
|--------------------|-----------------|
| `target_platform`  | `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam` |
| `target_env`       | `dev`, `qa`, `prod` |
| `target_operation` | `start`, `stop` |

**Flow:**

```
Validate required vars
  → Assert target_platform, target_env, target_operation are defined
  → Display execution scope (platform/env/sid and computed host group)
  → Conditionally import sap_stop.yml  (when target_operation == "stop")
  → Conditionally import sap_start.yml (when target_operation == "start")
```

### 4.2 `sap_stop.yml` — Stop Sequence

Stops all components in reverse-dependency order. Runs each component group serially (`serial: 100%` per group, but groups execute sequentially). Cluster maintenance is enabled before any component is stopped.

**Execution order:**

1. Enable Pacemaker cluster maintenance (`run_once: true` on ASCS/ERS cluster group)
2. Enable HANA DB maintenance (if HANA is the DB type)
3. Stop AAS
4. Stop PAS
5. Stop ERS (`ignore_errors: true` — ERS may already be failed-over)
6. Stop ASCS
7. Stop DB — branched by `sap_db_type`:
   - **HANA:** delegates to the `sap_start_stop` role
   - **Oracle:** imports `ora_sap_start_stop_lifecycle.yml` — raises an OEM blackout, stops DB and listener, then starts DB and listener, runs a Data Guard health check, and clears the blackout

### 4.3 `sap_start.yml` — Start Sequence

Mirrors the stop sequence in reverse. Cluster maintenance is disabled after all components are running.

**Execution order:**

1. Start DB — branched by `sap_db_type`:
   - **HANA:** delegates to the `sap_start_stop` role
   - **Oracle:** imports `ora_sap_start_stop_lifecycle.yml` — raises an OEM blackout, stops DB and listener, starts DB and listener (role-aware: PRIMARY opens / STANDBY mounts), runs a Data Guard health check, and clears the blackout
2. Start ASCS
3. Start ERS (`ignore_errors: true`)
4. Start PAS
5. Start AAS
6. Disable Pacemaker cluster maintenance (`run_once: true`)
7. Disable HANA DB maintenance (if applicable)

### 4.4 `sap_status.yml` — Status Check with Pre-flight

Executes host-level pre-checks before querying SAP process status.

**Logic:**

- Skips execution on Oracle DB hosts (identified by `sap_db_type == "oracle"`)
- Runs only on ASCS, PAS, AAS, and Web Dispatcher hosts
- Executes `/erpsoftware/sapops/scripts/ZLVM_Prechecks.sh` and validates its log output
- Delegates to `sap_status_check` role for sapcontrol `GetProcessList` evaluation

### 4.5 `sap_kernel_upgrade_lifecycle.yml` — Kernel Upgrade Orchestrator

The most complex playbook in the repository. It orchestrates a full kernel patching cycle including pre-check, system stop, upgrade (one host at a time), DB post-processing, system start, and validation.

**Required runtime variables:**

| Variable          | Description                  | Example                         |
|-------------------|------------------------------|---------------------------------|
| `target_platform` | Platform identifier          | `lama`                          |
| `target_env`      | Environment                  | `prod`                          |
| `target_sid`      | 3-char SAP SID               | `PLM`                           |
| `kernel_version`  | Version string matching staging directory name | `785_64_linuxx86_64` |

**Flow summary:**

```
1. Validate inputs (assert SID is 3 alphanumeric chars)
2. Check kernel staging directory exists on target hosts
3. Run sap_status.yml (pre-upgrade state capture)
4. Run sap_stop.yml
5. Kernel upgrade on ASCS/SCS/WD hosts (serial: 1 — one at a time)
6. DB post-processing (oraroot.sh on Oracle DB hosts)
7. Run sap_start.yml
8. Run kernel version validation
```

### 4.6 `ora_sap_start_stop_lifecycle.yml` — Oracle Full Maintenance Window

Orchestrates a complete Oracle DB maintenance cycle designed to be invoked from `sap_start.yml` or `sap_stop.yml` when `sap_db_type == "oracle"`. It also functions as a standalone AWX job template for Oracle-only maintenance windows.

**Required runtime variables:**

| Variable        | Description                                          | Example                                    |
|-----------------|------------------------------------------------------|--------------------------------------------|
| `target_hosts`  | Target host or inventory group for the Oracle DB     | `sap_lama_prod_plm_db`                     |
| `db_action`     | Operation to apply (passed from calling playbook)    | `start`, `stop`                            |
| `blackout_name` | Optional OEM blackout label                          | `PLM_maintenance_20260708` (defaults to auto-generated) |

**Flow:**

```
1. Guard — assert target_hosts and db_action are defined (never defaults to 'all')
2. Raise OEM blackout (oem_blackout role, blackout_action=start)
      Suppresses monitoring alerts before any DB change
3. Stop DB and listener (db_listener_ctl role, db_action=stop)
4. Start DB and listener — role-aware (db_listener_ctl role, db_action=start)
      PRIMARY: open database normally
      STANDBY: mount only (Data Guard standby)
5. Healthcheck and standby sync confirmation (db_healthcheck role)
6. Clear OEM blackout (oem_blackout role, blackout_action=stop)
      Cleared only after healthcheck confirms good state
```

> **Safety guard:** `target_hosts` has no implicit default. The first play asserts an explicit value is present. This is consistent with all other playbooks in the repository — no automation in this project defaults to targeting all hosts.

### 4.7 `ora_db_healthcheck.yml` — Oracle DB Health Check

A standalone playbook that runs Oracle DB health validation and Data Guard standby sync confirmation. Can be triggered independently from AWX as a read-only check with no system state changes.

**Required runtime variables:**

| Variable       | Description                                    | Example           |
|----------------|------------------------------------------------|-------------------|
| `target_hosts` | Target host or inventory group for Oracle DB   | `sap_lama_prod_plm_db` |

**Logic:**
- Asserts `target_hosts` is explicitly provided (same safety guard as the lifecycle playbook)
- Delegates to the `db_healthcheck` role for process-level health evaluation and Data Guard sync state

---

### 4.8 `oracle_db_patching_playbook.yml` — Oracle Out-of-Place Patching

Orchestrates a full Oracle out-of-place (OOP) patch cycle. The playbook is split into three discrete, independently runnable phases controlled by the `patching_step` variable. SAP is only taken down during `run_catsbp`.

**Required runtime variables:**

| Variable              | Description                                                | Example                   |
|-----------------------|------------------------------------------------------------|---------------------------|
| `target_platform`     | Platform identifier                                        | `galaxy`                  |
| `target_env`          | Environment                                                | `qa`                      |
| `target_sid`          | 3-char SAP SID                                             | `QGA`                     |
| `oracle_patch_version`| Patch version string (also used as the new `ORACLE_HOME` sub-dir) | `19.21.0.0`        |
| `change_number`       | Change record reference                                    | `CHG0012345`              |
| `patching_step`       | Phase selector                                             | `precheck`, `install_gold_image`, `run_catsbp` |

**Phase summary:**

| `patching_step`        | SAP downtime | What runs                                                                 |
|------------------------|-------------|---------------------------------------------------------------------------|
| `precheck`             | No          | Validates staging directory, FIX_CONTROL SQL, Oracle DB prerequisites; runs `sap_status.yml` |
| `install_gold_image`   | No          | Installs Oracle Gold Image + Release Update into `/oracle/<SID>/<version>` via SAP RUNINSTALLER; online, no restart |
| `run_catsbp`           | Yes         | Creates a guaranteed flashback restore point → stops SAP → runs CATSBP + datapatch → starts SAP → post-check |

**Flow summary:**

```
[Validate inputs]
  Assert platform/env/SID/version/change_number; verify host group exists
          │
   ┌──────┴──────────────────────┐
precheck              install_gold_image         run_catsbp
  │                       │                          │
Check staging dir    RUNINSTALLER           Create restore point
Run sap_status.yml   install gold image     Stop SAP (sap_stop.yml)
Run db_precheck.yml  into new ORACLE_HOME   Run CATSBP + datapatch
                                            Render dotfiles for new home
                                            Start SAP (sap_start.yml)
                                            Run db_postcheck.yml
```

**Staging directory layout (default):**

```
/backup/stage/<oracle_patch_version>/
  ├── SOFTWARE/LINUX_X86_64/db_home/   # Base release image
  ├── SBP/OPATCH/                      # OPatch update
  ├── SBP/GIRU/                        # Gold Image Release Update
  ├── RUNINSTALLER/SAP/                # SAP RUNINSTALLER wrapper
  └── <version>_FIX_CONTROL/          # FIX_CONTROL SQL (required for precheck)
```

---

### 4.9 `oracle_db_patch_rollback.yml` — Oracle Patch Rollback

Switches a patched Oracle DB back to its previous `ORACLE_HOME`. Designed to be run after a failed `run_catsbp` phase. Does **not** restore datafiles — use RMAN flashback or backup restore for data recovery.

**Required runtime variables:**

| Variable                    | Description                                                    | Example          |
|-----------------------------|----------------------------------------------------------------|------------------|
| `target_platform`           | Platform identifier                                            | `galaxy`         |
| `target_env`                | Environment                                                    | `qa`             |
| `target_sid`                | 3-char SAP SID                                                 | `QGA`            |
| `oracle_patch_version`      | Version being rolled back **from**                             | `19.21.0.0`      |
| `change_number`             | Change record reference                                        | `CHG0012345`     |
| `oracle_rollback_confirm`   | Explicit safety gate — must be set to `true`                   | `true`           |

**Flow:**

```
Validate inputs + assert oracle_rollback_confirm=true
  → Stop SAP (sap_stop.yml) [skippable via oracle_rollback_manage_sap=false]
  → Roll back ORACLE_HOME (oracle_db_patching role: rollback_home.yml, serial: 1)
  → Start SAP (sap_start.yml)
  → Post-rollback validation (db_healthcheck role)
```

**Safety guards:**
- The `oracle_rollback_confirm=true` flag is mandatory; the play aborts without it.
- `serial: 1` ensures a primary and its Data Guard standby are never switched simultaneously.
- Host group existence is asserted before any remote task runs.

---

## 5. Custom Roles

### 5.1 `cluster_maintenance`

Manages Pacemaker cluster maintenance mode for ASCS/ERS high-availability pairs.

**Task files:**
- `tasks/main.yml` — enables maintenance mode
- `tasks/disable.yml` — disables maintenance mode

**Logic (both directions):**

```
Check if pcs binary is installed
  → If not: end_host (skip this host gracefully)
Run: pcs status
  → Extract active node name from "Started on <node>" output
  → If current host is not the active node: end_host
Get current maintenance-mode property from cluster
  → Compare with desired state
  → If change needed: pcs property set maintenance-mode=<true|false>
Verify the property was set correctly
```

This role is deliberately conservative: only the node that currently has the cluster resource active executes the property change. This prevents duplicate actions in a two-node cluster.

### 5.2 `sap_kernel_upgrade`

Executes the actual kernel patching steps on a given host. Called with `serial: 1` to ensure upgrades are applied one host at a time.

**Default variables:**

```yaml
sap_sid: ""
is_webdisp: false
kernel_stage_dir: "/erpsoftware/sapops/media/kernelupg/{{ kernel_version }}"
kernel_extract_dir: "/tmp/kernel_{{ sap_sid | lower }}_{{ kernel_version }}"
```

**Task files and what each does:**

| Task File          | Purpose                                                                 |
|--------------------|-------------------------------------------------------------------------|
| `main_upgrade.yml` | Master orchestrator — imports all sub-tasks in order                    |
| `precheck.yml`     | Captures the currently running kernel version (`disp+work -version` or `sapwebdisp -v`) |
| `backup.yml`       | Creates a timestamped copy of the existing kernel directory (format: `YYYYMMDD_HHMMSS`) |
| `deploy.yml`       | Extracts SAR files from the staging directory using SAPCAR; copies extracted binaries to the kernel directory |
| `permissions.yml`  | Executes `saproot.sh` (ASCS hosts only) and `oraroot.sh` (Oracle DB hosts only) to fix kernel binary ownership |
| `version_check.yml`| Reads the post-upgrade kernel version and compares against pre-upgrade capture |
| `validation.yml`   | Multi-step validation: runs `sapcpe` if needed, verifies SYS kernel, queries all running instances |

**Kernel directory paths:**

- NetWeaver Central Kernel: `/sapmnt/{SID}/exe/uc/linuxx86_64`
- Web Dispatcher: `/sapmnt/{SID}/exe/linuxx86_64`
- Staging area: `/erpsoftware/sapops/media/kernelupg/{kernel_version}`
- Extraction working directory: `/tmp/kernel_{sid}_{kernel_version}`

### 5.3 `sap_start_stop`

A thin orchestration role that maps a host's inventory variables (`sap_component_type`, `sap_host_role`, `sap_db_type`) to the correct sapcontrol function name, then calls the `community.sap_operations.sap_control` collection role.

**Supported component types and their functions:**

| Component  | Start Function              | Stop Function               |
|------------|-----------------------------|-----------------------------|
| HANA DB    | `startsystem_sap_hana`      | `stopsystem_sap_hana`       |
| NetWeaver  | `start_all_nw`              | `stop_all_nw`               |

The function-to-action mapping is defined in `vars/operations/sap_control_functions.yml`:

```yaml
sap_control_function_map:
  nw:
    start: start_all_nw
    stop: stop_all_nw
    restart: restart_all_nw
```

### 5.4 `sap_status_check`

Detects SAP instances on the host and evaluates their process-list status against an expected state.

**Default variables:**

```yaml
sap_control_sid: ""
sap_control_function: "GetProcessList"
sap_expected_status: "GREEN"
```

**Task files:**

| Task File       | Purpose                                                           |
|-----------------|-------------------------------------------------------------------|
| `detect.yml`    | Uses `community.sap_libs.sap_system_facts` to discover instances |
| `get_status.yml`| Calls `community.sap_operations.sap_control` with `GetProcessList`|
| `evaluate.yml`  | Compares returned status against `sap_expected_status`; sets Ansible facts for downstream conditionals |

---

### 5.5 `db_healthcheck`

Evaluates Oracle DB health and confirms Data Guard standby synchronization state. Called by `ora_sap_start_stop_lifecycle.yml` after a start operation and available standalone via `ora_db_healthcheck.yml`.

**Capabilities:**
- Queries DB process status (comparable to `GetProcessList` for SAP NW but using Oracle-native checks)
- Validates Data Guard apply lag and synchronization state on STANDBY hosts
- Sets Ansible facts that downstream plays can use to gate further actions

### 5.6 `db_listener_ctl`

> **Superseded.** This role is retained for backwards compatibility. New automation should use `oracle_db_start_stop_task` (section 5.10), which consolidates this role with `oem_blackout` and `oracle_env_facts` and fixes several correctness issues (multi-listener handling, shutdown verification, blackout error surfacing).

Manages Oracle DB and listener start/stop with awareness of the host's Data Guard role.

**Role-aware behavior:**

| Host Role  | Start Behavior                        | Stop Behavior           |
|------------|---------------------------------------|-------------------------|
| `PRIMARY`  | Open database (normal `OPEN` mode)    | Shut down database      |
| `STANDBY`  | Mount only (keeps Data Guard sync)    | Shut down database      |

The role reads `sap_db_role` from inventory host variables to determine the appropriate action. This prevents a standby from inadvertently opening in read-write mode.

**Key variable:**

| Variable    | Source                 | Values              |
|-------------|------------------------|---------------------|
| `db_action` | Passed by calling play | `start`, `stop`     |
| `sap_db_role` | Inventory host var   | `PRIMARY`, `STANDBY`|

### 5.7 `oem_blackout`

> **Superseded.** Retained for backwards compatibility. Use `oracle_db_start_stop_task` (section 5.10) for new automation.

Manages Oracle Enterprise Manager (OEM) blackout windows to suppress monitoring alerts during planned maintenance.

**Key variable:**

| Variable         | Values          | Description                      |
|------------------|-----------------|----------------------------------|
| `blackout_action`| `start`, `stop` | Raise or clear the blackout      |
| `blackout_name`  | String          | Optional label for the blackout  |

The role is always called at the boundaries of a maintenance window — `start` before any DB change, `stop` only after the `db_healthcheck` role confirms the system is healthy.

### 5.8 `oracle_env_facts`

> **Superseded.** Retained for backwards compatibility. Environment discovery is now handled inside `oracle_db_start_stop_task` (section 5.10) via `tasks/env_facts.yml`.

Discovers Oracle environment parameters on a managed host and exposes them as Ansible facts consumed by other Oracle roles.

**Facts set (examples):**

| Fact              | Description                              |
|-------------------|------------------------------------------|
| `oracle_home`     | Path to the Oracle software home         |
| `oracle_sid`      | Oracle SID on the host                   |
| `oracle_db_role`  | Data Guard role (`PRIMARY` / `STANDBY`)  |

---

### 5.9 `oracle_db_start_stop_task`

Single consolidated orchestration point for Oracle DB start/stop. Replaces the three previously separate roles (`oracle_env_facts`, `db_listener_ctl`, `oem_blackout`) and fixes known correctness issues in each.

**Internal task files:**

| Task File           | Origin role       | Purpose                                                        |
|---------------------|-------------------|----------------------------------------------------------------|
| `env_facts.yml`     | `oracle_env_facts`| Discover `ORACLE_HOME`, `ORACLE_SID`, `TNS_ADMIN`; build `oracle_env` shell environment dict |
| `discovery.yml`     | `db_listener_ctl` | Discover all listener names from `listener.ora`                |
| `main.yml`          | `db_listener_ctl` | Orchestration wrapper with block/rescue/always; calls start or stop |
| `start.yml`         | `db_listener_ctl` | Start listeners + open DB (PRIMARY) or mount DB (STANDBY/DR)   |
| `stop.yml`          | `db_listener_ctl` | Pre-shutdown workload check, `shutdown immediate`, PMON verification |
| `blackout.yml`      | `oem_blackout`    | Dispatcher — routes to `blackout_start.yml` or `blackout_stop.yml` |
| `blackout_start.yml`| `oem_blackout`    | `emctl start blackout` with idempotency check                  |
| `blackout_stop.yml` | `oem_blackout`    | `emctl stop blackout`                                          |
| `diagnostics.yml`   | new               | Rescue path: captures PMON state, listener status, alert-log tail |

**Execution order with `manage_oem_blackout: true`:**
- `db_action=stop` → env discovery → **blackout START** → listener stop → `shutdown immediate` → PMON verify
- `db_action=start` → env discovery → listener start → `startup` (PRIMARY) or `startup mount` (STANDBY) → **blackout STOP**

**Key variables:**

| Variable | Default | Description |
|----------|---------|-------------|
| `db_action` | `status` | `start` or `stop`; invalid default causes a loud assert failure |
| `manage_oem_blackout` | `false` | Bracket the DB action with an OEM blackout |
| `database_role` / `sap_db_role` | `primary` | `standby` / `dr` → mount instead of open |
| `start_DR_recovery` | `false` | Start managed redo apply after mounting a standby |
| `oracle_stop_precheck_sessions` | `true` | Report active sessions and open transactions before shutdown |
| `oracle_stop_abort_on_active_sessions` | `false` | Refuse shutdown while sessions are connected |
| `oracle_shutdown_timeout` | `1800` | Hard ceiling (seconds) on `shutdown immediate` |
| `oem_blackout_fail_on_error` | `false` | OEM agent failures warn and continue by default |
| `oem_blackout_duration` | `""` | OEM blackout duration passed as `-d`; empty = indefinite |
| `oracle_collect_diagnostics_on_failure` | `true` | Run `diagnostics.yml` from the rescue path |

**Correctness fixes vs. old roles:**
1. All discovered listeners are started/stopped (old `db_listener_ctl` only processed the first).
2. `failed_when: false` removed from listener tasks — real errors now fail the play.
3. `shutdown immediate` traps SQL errors and is followed by an independent PMON-absence check with retries.
4. Blackout errors are surfaced rather than swallowed; they are non-fatal by default.
5. Pre-shutdown workload check with a 30-minute ceiling on the shutdown added.

---

### 5.10 `oracle_db_patching`

Executes Oracle out-of-place patching steps. Called by `oracle_db_patching_playbook.yml` (section 4.8) and `oracle_db_patch_rollback.yml` (section 4.9).

**Task files:**

| Task File               | Phase              | Purpose                                                       |
|-------------------------|--------------------|---------------------------------------------------------------|
| `db_precheck.yml`       | `precheck`         | Run SQL-based prerequisite checks against the running database |
| `install_gold_image.yml`| `install_gold_image`| Execute SAP RUNINSTALLER to install Gold Image + Release Update into new `ORACLE_HOME` |
| `prepare_logdir.yml`    | `run_catsbp`       | Create patch log directory                                    |
| `shutdown_db.yml`       | `run_catsbp`       | Stop the database (called after SAP is already down)          |
| `oracle_run_catsbp.yml` | `run_catsbp`       | Execute CATSBP (SBP post-install), render dotfiles for new home |
| `catsbp_summary.yml`    | `run_catsbp`       | Parse and display CATSBP result summary                       |
| `read_invalid_baseline.yml` | `run_catsbp`   | Detect invalid objects before datapatch                       |
| `db_postcheck.yml`      | `run_catsbp`       | Post-patch SQL health check                                   |
| `rollback_home.yml`     | rollback           | Repoint `ORACLE_HOME` back to the previous home               |
| `wait_instance_down.yml`| utility            | Poll until Oracle instance is confirmed down                  |
| `db_wallet.yml`         | utility            | Manage Oracle wallet configuration                            |

**Key default variables:**

| Variable | Default | Description |
|----------|---------|-------------|
| `oracle_user` | `oracle` | OS user owning the database |
| `oracle_base_path` | `/oracle/<SID>` | Oracle base directory |
| `oracle_target_home` | `/oracle/<SID>/<oracle_patch_version>` | New Oracle home installed by Gold Image step |
| `oracle_version_dir` | `19` | Legacy version sub-dir; overridden to `oracle_patch_version` after CATSBP |
| `oracle_stage_root` | `/backup/stage/<oracle_patch_version>` | Staging root (overridden by `patching_stage_dir` in `oracle_patching_common.yml`) |
| `oracle_runinstaller_bin` | `<stage>/RUNINSTALLER/SAP/RUNINSTALLER` | SAP RUNINSTALLER wrapper |
| `oracle_goldimage_ignore_prereq_warnings` | `true` | Pass `–ignorePrereqFailure` to RUNINSTALLER |
| `oracle_cv_assume_distid` | `OL8` | CVU distribution override; set to `OL9` on RHEL 9 hosts |
| `oracle_create_restore_point` | `true` | Create a guaranteed flashback restore point before CATSBP |

---

## 6. Ansible Collections

Both collections are vendored in-tree under `collections/ansible_collections/community/`. They are not fetched from Ansible Galaxy at runtime.

### 6.1 `community.sap_operations`

Provides reusable SAP operational roles.

**Included roles:**

| Role                   | Purpose                                                  |
|------------------------|----------------------------------------------------------|
| `sap_control`          | Core role: executes any `sapcontrol` function on a host  |
| `sap_firewall`         | Manages firewall rules for SAP ports                     |
| `sap_hana_backint`     | Manages SAP HANA Backint backup operations               |
| `sap_hana_sr_takeover` | Executes SAP HANA System Replication takeover            |
| `sap_profile_update`   | Reads and writes SAP instance profile parameters         |
| `sap_rfc`              | RFC-based operations (deprecated — see sap_libs note)    |

**`sap_control` role — key variables:**

| Variable                          | Default   | Description                                                  |
|-----------------------------------|-----------|--------------------------------------------------------------|
| `sap_control_function`            | required  | sapcontrol function name to execute                          |
| `sap_control_sid`                 | `""`      | Target SID; empty means all detected instances               |
| `sap_control_cleanipc`            | `true`    | Run `cleanipc` after a stop operation                        |
| `sap_control_use_sap_system_facts`| `false`   | Auto-detect instances via `sap_system_facts` module          |
| `sap_control_async_retries`       | `60`      | Number of retries when polling async sapcontrol operations   |
| `sap_control_async_delay`         | `10`      | Seconds between retries                                      |

**`sap_control` function naming convention:**

Functions follow the pattern `[ACTION]_[SCOPE]_[TARGET]`:

- Actions: `start`, `stop`, `restart`, `startsystem`, `stopsystem`, `restartsystem`, `updatesystem`
- Scope: `all`, `sap` (specific SID)
- Target: `hana`, `nw`, `sap`

Examples: `start_all_nw`, `stopsystem_sap_hana`, `restart_sap_nw`

**Platform and Python requirements for `sap_control`:**

| Node Type     | Requirement                                   |
|---------------|-----------------------------------------------|
| Control node  | Python 3.11+, Ansible 2.18+                   |
| Managed nodes | RHEL 8.x / 9.x / 10.x for SAP, or SUSE SP5–SP7 / 16.0 |

### 6.2 `community.sap_libs`

Provides Ansible modules (Python plugins) for direct SAP system interaction.

**Modules:**

| Module                         | Description                                                       | Dependencies         |
|--------------------------------|-------------------------------------------------------------------|----------------------|
| `sap_system_facts`             | Discovers SAP instances on a host; sets Ansible facts             | none                 |
| `sap_control_exec`             | Low-level sapcontrol command executor                             | `sapcontrol` in PATH |
| `sapcar_extract`               | Extracts SAP archive (`.SAR`) files using the SAPCAR binary       | SAPCAR binary        |
| `sap_hdbsql`                   | Executes SQL against SAP HANA via `hdbsql`                        | HANA client          |
| `sap_task_list_execute`        | Executes SAP batch task lists                                     | none                 |
| `sap_company`                  | Creates/manages SAP client/company objects                        | PyRFC (deprecated)   |
| `sap_snote`                    | Applies SAP support notes                                         | PyRFC (deprecated)   |
| `sap_user`                     | Creates/manages SAP user accounts                                 | PyRFC (deprecated)   |
| `sap_pyrfc`                    | Generic PyRFC wrapper                                             | PyRFC (deprecated)   |
| `sap_hostctrl_exec`            | Executes SAP host control (saphostctrl) commands                  | saphostctrl          |

**Module utilities:**

| Utility                             | Purpose                                                  |
|-------------------------------------|----------------------------------------------------------|
| `pyrfc_handler.py`                  | Manages PyRFC connection lifecycle                       |
| `sapstartsrv_client.py`             | Client implementation for the `sapstartsrv` SOAP API     |
| `swpm2_parameters_inifile_generate.py` | Generates SAP SWPM parameter `.ini` files             |

> **Note on PyRFC:** Modules that depend on PyRFC (`sap_company`, `sap_snote`, `sap_user`, `sap_pyrfc`) are deprecated. PyRFC development ceased in 2024. These modules should not be used for new automation.

---

## 7. Variables and Catalog

### 7.1 `vars/sap_system_catalog.yml`

A machine-readable registry of all managed SAP systems. This file lives in `vars/` — it is **not** part of the inventory and is **not** an inventory source. Its purpose is to maintain a single authoritative list of every SAP system under automation scope, independent of which environment's inventory is loaded.

**Location:** `vars/sap_system_catalog.yml` — loaded explicitly by playbooks that need it, not auto-imported.

**Field reference:**

| Field             | Required | Description                                                           |
|-------------------|----------|-----------------------------------------------------------------------|
| `platform`        | Yes      | SAP landscape platform — matches `target_platform` survey variable    |
| `environment`     | Yes      | Environment tier — matches `target_env` survey variable               |
| `sid`             | Yes      | 3-character SAP System ID (uppercase)                                 |
| `db_type`         | Yes      | Database engine: `oracle` or `hana`                                   |
| `group_prefix`    | Yes      | Root of the Ansible inventory group name for this system              |
| `business_owner`  | No       | Functional owner team                                                 |
| `technical_owner` | No       | Technical operations team                                             |
| `criticality`     | No       | Business criticality: `low`, `medium`, `high`                         |

**Full structure example:**

```yaml
sap_system_catalog:
  - platform: lama
    environment: dev
    sid: DLM
    db_type: oracle
    group_prefix: sap_lama_dev_dlm
    business_owner: SAP Basis
    technical_owner: SAP Basis
    criticality: low

  - platform: lama
    environment: prod
    sid: PLM
    db_type: oracle
    group_prefix: sap_lama_prod_plm
    business_owner: SAP Basis
    technical_owner: SAP Basis
    criticality: medium

  - platform: lama
    environment: prod
    sid: DLM
    db_type: oracle
    group_prefix: sap_lama_prod_dlm
    business_owner: SAP Basis
    technical_owner: SAP Basis
    criticality: high
```

**Use cases:**

1. **Onboarding reference** — when adding a new SID, the catalog is the first place to register it. The `group_prefix` field is then used to derive all inventory group names (`_ascs`, `_ers`, `_pas`, `_aas`, `_db`).

2. **Input validation** — playbooks can load the catalog and assert that the (`target_platform`, `target_env`, `target_sid`) combination supplied at runtime is a known, registered system before any host is touched.

3. **DB-type awareness without inventory inspection** — rather than querying inventory host variables at the play level, a playbook can look up `db_type` from the catalog to decide upfront whether to branch to Oracle or HANA logic.

4. **Landscape auditing and reporting** — the structured YAML can be consumed by reporting scripts or pipelines to generate a system landscape overview (e.g. number of Oracle vs. HANA systems per environment).

5. **Self-documentation** — new operators can read this single file to understand the full scope of automated systems without navigating inventory directories.

> **Important:** The catalog is a supplementary reference file. The inventory (`inventories/<env>/hosts.yml`) remains the authoritative source of host addresses and per-host variables. Keep both in sync when onboarding new systems.

### 7.2 `vars/operations/sap_control_functions.yml`

Maps abstract operations to concrete `sapcontrol` function names, keeping playbook logic free of implementation details.

```yaml
sap_control_function_map:
  nw:
    start: start_all_nw
    stop: stop_all_nw
    restart: restart_all_nw
```

### 7.3 `vars/oracle_patching_common.yml`

Shared play-level variables loaded via `vars_files:` by every play in `oracle_db_patching_playbook.yml`. Contains only values that plays need before any role is loaded (i.e. referenced in `hosts:`, `serial:`, or play-level tasks). Role-scoped variables remain in `roles/oracle_db_patching/defaults/main.yml` so they can be overridden per environment via inventory.

```yaml
# Staging root — must match where patch media is uploaded
patching_stage_dir: "/backup/stage/{{ oracle_patch_version }}"

# Safety: never patch a primary and its standby concurrently
oracle_patching_serial: 1
```

> **Scope rule:** `vars_files` (precedence 13) overrides role `defaults/` (precedence 1) and cannot itself be overridden by inventory `group_vars` or `host_vars`. This file therefore only holds values the plays themselves need before roles are loaded. Environment-specific tuning belongs in `roles/oracle_db_patching/defaults/main.yml` or inventory group_vars.

---

## 8. Data Flows

### 8.1 Kernel Upgrade Lifecycle Data Flow

```
Operator provides:
  target_platform, target_env, target_sid, kernel_version
           │
           ▼
[Input Validation]
  Assert SID = 3 alphanumeric characters
           │
           ▼
[Pre-flight: Staging Check]
  Verify /erpsoftware/sapops/media/kernelupg/{kernel_version} exists
  on all target hosts
           │
           ▼
[Status Capture — sap_status.yml]
  Run GetProcessList on all NW instances
  Record pre-upgrade state
           │
           ▼
[System Stop — sap_stop.yml]
  Enable Pacemaker maintenance mode (active node only)
  AAS → PAS → ERS → ASCS → DB (stop sequence)
           │
           ▼
[Kernel Upgrade — serial: 1 per host]
  For each ASCS / SCS / Web Dispatcher host:
    1. disp+work -version  → capture current version string
    2. cp -rp /sapmnt/{SID}/exe/uc/linuxx86_64 → backup with timestamp
    3. SAPCAR -xvf *.SAR → extract to /tmp/kernel_{sid}_{version}/
    4. cp extracted/* → /sapmnt/{SID}/exe/uc/linuxx86_64/
    5. saproot.sh (ASCS only) — fix binary ownership/permissions
    6. oraroot.sh (Oracle DB hosts) — fix Oracle-specific permissions
           │
           ▼
[System Start — sap_start.yml]
  DB → ASCS → ERS → PAS → AAS (start sequence)
  Disable Pacemaker maintenance mode
           │
           ▼
[Post-Upgrade Validation]
  disp+work -version → compare against pre-upgrade capture
  Run sapcpe if SYS kernel mismatch detected
  Validate all running instances report GREEN status
```

### 8.2 Start/Stop Lifecycle Data Flow

```
Operator provides:
  target_platform, target_env, target_operation (start|stop)
           │
           ▼
[Validation]
  All three variables present?
  Compute: sap_{{ platform }}_{{ env }}_{{ sid }}
  Display: execution scope to operator
           │
       ┌───┴───┐
    stop?     start?
       │         │
       ▼         ▼
  [sap_stop]  [sap_start]
  Enable CM   Start DB ──────────┐
  Stop AAS        (branch by     │
  Stop PAS         db_type)      │
  Stop ERS    Start ASCS    ┌────┴──────┐
  Stop ASCS   Start ERS   HANA       Oracle
  Stop DB ──────────┐     role    ora_lifecycle
  (branch by        │     ▼        ▼
   db_type)    Start PAS  stop   OEM blackout
       │        Start AAS  ──    stop+start DB
       │        Disable CM       healthcheck
  ┌────┴──────┐                  clear blackout
HANA       Oracle
role    ora_lifecycle
▼        ▼
HANA    OEM blackout
stop    stop+start DB
        healthcheck
        clear blackout
```

Legend: CM = Cluster Maintenance (Pacemaker) | ora_lifecycle = `ora_sap_start_stop_lifecycle.yml`

### 8.3 Cluster Maintenance Data Flow

```
Role invoked on all ASCS/ERS hosts simultaneously
           │
           ▼
[Check PCS present]
  which pcs → not found → end_host
           │
           ▼
[Get Cluster Status]
  pcs status → parse output
  Extract: "Started on <node_name>"
           │
           ▼
[Active Node Guard]
  inventory_hostname == active_node?
  No → end_host (silent, not an error)
  Yes → continue
           │
           ▼
[Read Current Property]
  pcs property show maintenance-mode
           │
           ▼
[Conditional Set]
  Desired ≠ Current?
  Yes → pcs property set maintenance-mode=<value>
  No  → skip (idempotent)
           │
           ▼
[Verify]
  Read property again, assert matches desired
```

### 8.4 Oracle DB Patching Data Flow

```
Operator provides:
  target_platform, target_env, target_sid, oracle_patch_version,
  change_number, patching_step
           │
           ▼
[Input Validation] (localhost, run_once)
  Assert SID = 3 alphanumeric chars, env in [dev/qa/prod],
  version matches n.n.n.n, change_number present
  Assert host group exists and is populated
           │
     ┌─────┴──────────────────────────┐────────────────────────────┐
  precheck            install_gold_image                      run_catsbp
     │                       │                                    │
Check staging dir        RUNINSTALLER                   Create guaranteed
Run sap_status.yml       install Gold Image              restore point
Run db_precheck.yml      into /oracle/<SID>/<version>    (flashback anchor)
(SQL checks on            No DB restart required              │
 running database)                                     Stop SAP (sap_stop.yml)
                                                             │
                                                       shutdown immediate
                                                       PMON-gone verify
                                                             │
                                                       CATSBP (SBP post-install)
                                                       datapatch
                                                       Re-render dotfiles for
                                                         new ORACLE_HOME
                                                             │
                                                       Start SAP (sap_start.yml)
                                                             │
                                                       db_postcheck.yml
                                                       (SQL validation)
```

**Rollback path (oracle_db_patch_rollback.yml):**

```
Operator provides:
  target_platform, target_env, target_sid,
  oracle_patch_version (version to roll back FROM),
  change_number, oracle_rollback_confirm=true
           │
           ▼
[Validation] Assert rollback_confirm=true; assert host group populated
           │
           ▼
Stop SAP (sap_stop.yml)  [skip with oracle_rollback_manage_sap=false]
           │
           ▼
rollback_home.yml (serial: 1)
  Switch ORACLE_HOME back to previous home recorded in catsbp marker
           │
           ▼
Start SAP (sap_start.yml)
           │
           ▼
db_healthcheck role — validate DB and Data Guard state
```

---

## 9. Dependencies

### 9.1 Control Node Requirements

| Component       | Version          | Notes                              |
|-----------------|------------------|------------------------------------|
| Ansible         | 2.18+            | Required for collection features   |
| Python          | 3.11+            | Control node interpreter           |
| `jmespath`      | Any              | Required for Ansible `json_query`  |
| `net` (Python)  | Any              | Network utility library            |
| `openssh-clients` | OS package     | SSH transport                      |
| `krb5-workstation` | OS package    | Kerberos authentication (if used)  |

### 9.2 Managed Node Requirements

| Component       | Requirement                                                          |
|-----------------|----------------------------------------------------------------------|
| OS              | RHEL 8.x, 9.x, or 10.x for SAP; or SUSE SAP SP5, SP6, SP7, or 16.0 |
| Python          | 3.9+                                                                 |
| `sapcontrol`    | In `PATH` for the `<sid>adm` user                                    |
| `SAPCAR`        | Binary accessible to the executing user (for kernel extraction)      |
| `disp+work`     | Present in the kernel directory for version capture                  |

### 9.3 Filesystem Path Dependencies

The following paths must exist on managed nodes before playbooks run:

| Path                                                              | Purpose                              | Who Creates It   |
|-------------------------------------------------------------------|--------------------------------------|------------------|
| `/erpsoftware/sapops/media/kernelupg/{kernel_version}/`           | Kernel SAR file staging area         | SAP Basis team   |
| `/sapmnt/{SID}/exe/uc/linuxx86_64/`                               | Central NetWeaver kernel directory   | SAP installation |
| `/sapmnt/{SID}/exe/linuxx86_64/`                                  | Web Dispatcher kernel directory      | SAP installation |
| `/erpsoftware/sapops/scripts/ZLVM_Prechecks.sh`                   | Pre-check validation shell script    | Repo (`files/ZLVM_Prechecks.sh`) |
| `/backup/stage/{oracle_patch_version}/`                           | Oracle patch media staging root      | SAP Basis team   |
| `/oracle/{SID}/{oracle_patch_version}/`                           | New Oracle home (Gold Image target)  | Created by RUNINSTALLER |

### 9.4 SAP System Dependencies

- **SAP applications supported:** SAP HANA 2.0 SPS04+, S/4HANA 2023, BW/4HANA 2023, NetWeaver 7.50+
- **High Availability:** Pacemaker/PCS cluster for ASCS/ERS
- **Databases:** Oracle (with listener on port 1521) or SAP HANA

---

## 10. Security and Access Model

### 10.1 Authentication Chain

```
Ansible Control Node
        │  SSH (key-based, no password prompt)
        ▼
Remote Host (logged in as: devops)
        │  sudo → become
        ▼
<sid>adm user (for sapcontrol, disp+work, sapwebdisp)
        │  or
        ▼
root (for saproot.sh, oraroot.sh, SAPCAR extraction)
```

All privilege escalation uses `sudo`. The `devops` user must be configured in `/etc/sudoers` (or a sudoers drop-in) to allow:
- Becoming `<sid>adm` without a password
- Becoming `root` for kernel permission scripts

### 10.2 SSH Configuration

Host key checking is disabled in `ansible.cfg`:

```ini
[defaults]
host_key_checking = False
```

This is a deliberate trade-off for automation reliability in a controlled internal network. SSH key distribution to all managed hosts is a prerequisite for any playbook run.

### 10.3 Sensitive Operations

| Operation          | Privilege Required | Script/Command             |
|--------------------|-------------------|----------------------------|
| Kernel extraction  | `<sid>adm`        | SAPCAR binary              |
| Kernel copy        | `<sid>adm`        | `cp` with `become_user`    |
| Fix NW permissions | `root`            | `saproot.sh`               |
| Fix Oracle perms   | `root`            | `oraroot.sh`               |
| Cluster control    | `root` or cluster admin | `pcs property set`    |

---

## 11. Code Quality and CI/CD

### 11.1 Linting Configuration

The repository and its collections include tooling for automated code quality:

- **`.ansible-lint`** — Ansible playbook and role linting rules
- **`.yamllint`** — YAML formatting enforcement
- **`.pre-commit-config.yaml`** — Git hook integration for pre-commit checks

### 11.2 GitHub Actions Workflows

Workflows are defined within the `community.sap_operations` collection and cover:

| Workflow                  | Triggered On                          |
|---------------------------|---------------------------------------|
| `ansible-lint` (per role) | Push / PR to collection source        |
| `ansible-test-sanity`     | Push / PR                             |
| `codespell`               | Push / PR (catches typos in docs)     |

Linting coverage includes all major roles: `sap_control`, `sap_firewall`, `sap_hana_backint`, `sap_hana_sr_takeover`, `sap_profile_update`.

### 11.3 VS Code Workspace Settings

```json
{
    "github.copilot.chat.scope": "workspace",
    "git.autorefresh": true,
    "git.autofetch": "all"
}
```

The workspace is scoped to the repository root for Copilot context. Git auto-fetch keeps the working tree current.

---

## 12. Setup and Deployment

### 12.1 Control Node Setup

**Step 1 — Install system dependencies**

```bash
# RHEL / CentOS
dnf install openssh-clients krb5-workstation python3.11
```

**Step 2 — Install Python packages**

```bash
pip3 install -r requirements.txt
# Installs: jmespath, net
```

**Step 3 — Install Ansible**

```bash
pip3 install ansible>=2.18
```

Collections are vendored in-tree and do not require a separate `ansible-galaxy install` step. The `requirements.yml` at the repository root is intentionally empty.

**Step 4 — Configure SSH access**

Ensure the `devops` user SSH public key is present in `~/.ssh/authorized_keys` on all managed hosts listed in the inventories.

**Step 5 — Verify `ansible.cfg`**

The `ansible.cfg` in the repository root is automatically picked up when Ansible is invoked from the repository directory. Key settings:

```ini
[defaults]
roles_path = ./roles
collections_path = ./collections:/usr/share/ansible/collections:./.ansible/collections
host_key_checking = False
retry_files_enabled = False
stdout_callback = yaml
timeout = 60
forks = 20
interpreter_python = auto_silent

[privilege_escalation]
become = True
become_method = sudo
```

### 12.2 Running a Start/Stop Operation

Note: This is just for validating the code. actual execution happens in AWX.

```bash
# Stop DLM system in development
ansible-playbook playbooks/sap_start_stop_lifecycle.yml \
  -i inventories/dev \
  -e "target_platform=lama target_env=dev target_sid=dlm target_operation=stop"

# Start PLM system in production
ansible-playbook playbooks/sap_start_stop_lifecycle.yml \
  -i inventories/prod \
  -e "target_platform=lama target_env=prod target_sid=plm target_operation=start"
```

### 12.3 Running a Kernel Upgrade

Note: This is just for validating the code. actual execution happens in AWX.


```bash
# Upgrade DLM kernel in production
# Prerequisites: SAR files must already be present in
#   /erpsoftware/sapops/media/kernelupg/785_64_linuxx86_64/
#   on all DLM hosts

ansible-playbook playbooks/sap_kernel_upgrade_lifecycle.yml \
  -i inventories/prod \
  -e "target_platform=lama target_env=prod target_sid=dlm kernel_version=785_64_linuxx86_64"
```

### 12.4 Running a Status Check

Note: This is just for validating the code. actual execution happens in AWX.


```bash
ansible-playbook playbooks/sap_status.yml \
  -i inventories/prod \
  -e "target_platform=lama target_env=prod target_sid=plm"
```

### 12.5 Executing Only Specific Phases (Kernel Upgrade)

Note: This is just for validating the code. actual execution happens in AWX.


Because `sap_kernel_upgrade_lifecycle.yml` uses Ansible tags on each major phase, individual phases can be run in isolation using `--tags`:

```bash
# Run only the validation phase post-upgrade
ansible-playbook playbooks/sap_kernel_upgrade_lifecycle.yml \
  -i inventories/prod \
  -e "target_platform=lama target_env=prod target_sid=plm kernel_version=785_64_linuxx86_64" \
  --tags validation
```

### 12.6 Running an Oracle DB Patch (out-of-place)

Note: This is just for validating the code. actual execution happens in AWX.

Oracle patching runs in three separate AWX job template executions, each targeting a different `patching_step`.

```bash
# Step 1 — Precheck (online, no downtime)
ansible-playbook playbooks/oracle_db_patching_playbook.yml \
  -i inventories/qa \
  -e "target_platform=galaxy target_env=qa target_sid=qga" \
  -e "oracle_patch_version=19.21.0.0 change_number=CHG0012345 patching_step=precheck"

# Step 2 — Install Gold Image (online, no downtime)
ansible-playbook playbooks/oracle_db_patching_playbook.yml \
  -i inventories/qa \
  -e "target_platform=galaxy target_env=qa target_sid=qga" \
  -e "oracle_patch_version=19.21.0.0 change_number=CHG0012345 patching_step=install_gold_image"

# Step 3 — CATSBP / datapatch (SAP downtime window)
ansible-playbook playbooks/oracle_db_patching_playbook.yml \
  -i inventories/qa \
  -e "target_platform=galaxy target_env=qa target_sid=qga" \
  -e "oracle_patch_version=19.21.0.0 change_number=CHG0012345 patching_step=run_catsbp"
```

### 12.7 Rolling Back an Oracle DB Patch

Note: This is just for validating the code. actual execution happens in AWX.

```bash
ansible-playbook playbooks/oracle_db_patch_rollback.yml \
  -i inventories/qa \
  -e "target_platform=galaxy target_env=qa target_sid=qga" \
  -e "oracle_patch_version=19.21.0.0 change_number=CHG0012345" \
  -e "oracle_rollback_confirm=true"
```

> To roll back without touching SAP (if SAP is already down): add `-e oracle_rollback_manage_sap=false`.

---

## 13. Key Runtime Parameters Reference

### 13.1 Playbook-Level Parameters

| Parameter               | Required | Description                                 | Valid Values                                        |
|-------------------------|----------|---------------------------------------------|-----------------------------------------------------|
| `target_platform`       | Yes      | SAP landscape platform identifier           | `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam` |
| `target_env`            | Yes      | Target environment                          | `dev`, `qa`, `prod`                                 |
| `target_sid`            | Conditional | 3-char SAP System ID (required for kernel upgrade and Oracle patching) | `DLM`, `PLM`, `BSA`, `DGA`, `DBX`, `DLX` (uppercase) |
| `target_operation`      | Yes (start/stop) | Lifecycle operation               | `start`, `stop`                                     |
| `kernel_version`        | Yes (kernel upgrade) | Staging directory name / kernel version | e.g. `785_64_linuxx86_64` |
| `oracle_patch_version`  | Yes (Oracle patching) | Patch version string; also becomes the new `ORACLE_HOME` sub-directory | e.g. `19.21.0.0` |
| `patching_step`         | Yes (Oracle patching) | Phase of the Oracle patch workflow | `precheck`, `install_gold_image`, `run_catsbp` |
| `change_number`         | Yes (Oracle patching/rollback) | Change management record reference | e.g. `CHG0012345` |
| `oracle_rollback_confirm` | Yes (Oracle rollback) | Explicit safety gate | `true` |

### 13.2 SAP Control Role Parameters

| Parameter                          | Default | Description                                               |
|------------------------------------|---------|-----------------------------------------------------------|
| `sap_control_function`             | —       | sapcontrol function to execute (required)                 |
| `sap_control_sid`                  | `""`    | SID to target; blank = all discovered instances           |
| `sap_control_cleanipc`             | `true`  | Run `cleanipc` after stop operations                      |
| `sap_control_use_sap_system_facts` | `false` | Auto-discover instances via `sap_system_facts`            |
| `sap_control_async_retries`        | `60`    | Retry count for async sapcontrol polling                  |
| `sap_control_async_delay`          | `10`    | Seconds between async polling retries                     |

### 13.3 Kernel Upgrade Role Parameters

| Parameter           | Default                                                                 | Description                         |
|---------------------|-------------------------------------------------------------------------|-------------------------------------|
| `sap_sid`           | `""`                                                                    | SID of the system being upgraded    |
| `is_webdisp`        | `false`                                                                 | Set `true` for Web Dispatcher hosts |
| `kernel_stage_dir`  | `/erpsoftware/sapops/media/kernelupg/{{ kernel_version }}`              | Path to SAR staging directory       |
| `kernel_extract_dir`| `/tmp/kernel_{{ sap_sid \| lower }}_{{ kernel_version }}`               | Temporary extraction working dir    |

### 13.4 Oracle DB Patching Role Parameters (`oracle_db_patching`)

| Parameter | Default | Description |
|-----------|---------|-------------|
| `oracle_user` | `oracle` | OS user owning the database |
| `oracle_dba_group` | `dba` | DBA OS group |
| `oracle_base_path` | `/oracle/<SID>` | Oracle base directory |
| `oracle_target_home` | `/oracle/<SID>/<oracle_patch_version>` | New ORACLE_HOME after Gold Image install |
| `oracle_version_dir` | `19` | Legacy version dir used in dotfile templates (overridden post-CATSBP) |
| `oracle_stage_root` | `/backup/stage/<oracle_patch_version>` | Staging root (overridden by `patching_stage_dir`) |
| `oracle_runinstaller_bin` | `<stage>/RUNINSTALLER/SAP/RUNINSTALLER` | SAP RUNINSTALLER wrapper binary |
| `oracle_cv_assume_distid` | `OL8` | CVU distribution override — set to `OL9` on RHEL 9 hosts |
| `oracle_goldimage_ignore_prereq_warnings` | `true` | Pass `–ignorePrereqFailure` to RUNINSTALLER |
| `oracle_create_restore_point` | `true` | Create a guaranteed flashback restore point before CATSBP |
| `oracle_rollback_manage_sap` | `true` | Stop/start SAP around a rollback (set `false` if SAP is already down) |

### 13.5 Oracle DB Start/Stop Task Role Parameters (`oracle_db_start_stop_task`)

| Parameter | Default | Description |
|-----------|---------|-------------|
| `db_action` | `status` | `start` or `stop` |
| `manage_oem_blackout` | `false` | Bracket the DB action with an OEM blackout |
| `database_role` / `sap_db_role` | `primary` | `standby` / `dr` mounts instead of opens |
| `start_DR_recovery` | `false` | Start managed redo apply on standby after mount |
| `oracle_stop_precheck_sessions` | `true` | Report active sessions before shutdown |
| `oracle_stop_abort_on_active_sessions` | `false` | Abort shutdown if active sessions exist |
| `oracle_shutdown_timeout` | `1800` | Hard ceiling (seconds) on `shutdown immediate` |
| `oem_blackout_fail_on_error` | `false` | OEM agent failures are warnings by default |
| `oem_blackout_duration` | `""` | OEM blackout duration passed as `-d`; empty = indefinite |

---

*This document was generated from direct analysis of the repository source and updated on 2026-08-16 to reflect the 94-commit merge into the `development` branch (Oracle patching, new platforms, role consolidation). For operational runbooks, change management procedures, or escalation paths, consult the SAP Basis team internal wiki.*
