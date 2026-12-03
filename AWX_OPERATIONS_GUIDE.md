# SAP Operations — AWX Job Templates & Survey Prerequisites

**Platform:** Ansible AWX  
**Repository:** sap_operations  
**Organization:** Kenvue Brands LLC  
**Last Updated:** 2026-08-16

---

## Table of Contents

1. [Overview](#1-overview)
2. [AWX Job Templates](#2-awx-job-templates)
3. [Kernel Upgrade — Prerequisites & Survey Setup](#3-kernel-upgrade--prerequisites--survey-setup)
4. [Start / Stop Lifecycle — Prerequisites & Survey Setup](#4-start--stop-lifecycle--prerequisites--survey-setup)
5. [Status Check — Prerequisites & Survey Setup](#5-status-check--prerequisites--survey-setup)
6. [Oracle DB — Prerequisites & Survey Setup](#6-oracle-db--prerequisites--survey-setup)
7. [Oracle DB Patching — Prerequisites & Survey Setup](#7-oracle-db-patching--prerequisites--survey-setup)
8. [Common AWX Prerequisites (All Jobs)](#8-common-awx-prerequisites-all-jobs)
9. [Survey Field Reference](#9-survey-field-reference)
10. [Maintenance Procedures for Surveys](#10-maintenance-procedures-for-surveys)

---

## 1. Overview

This document covers **AWX-specific prerequisites** for triggering job templates in the `sap_operations` repository. It focuses on:

- What must be prepared **before** launching a job (filesystem staging, survey values, etc.)
- How AWX surveys map to playbook variables
- How to keep survey dropdown options in sync with the actual environment

> **Key principle:** AWX surveys collect the runtime variables that playbooks require (e.g. `target_platform`, `kernel_version`). For dropdown (Multiple Choice) fields, the value must exist in the list — if it is not there, the job cannot be triggered with that value. For free-text fields (e.g. `target_sid`), the playbook validates the input at runtime. Survey lists must be updated whenever the underlying resources change.

---

## 2. AWX Job Templates

| Job Template Name                     | Playbook                              | Survey Required |
|---------------------------------------|---------------------------------------|-----------------|
| SAP Kernel Upgrade                    | `sap_kernel_upgrade_lifecycle.yml`    | Yes             |
| SAP Start / Stop Lifecycle            | `sap_start_stop_lifecycle.yml`        | Yes             |
| SAP Status Check                      | `sap_status.yml`                      | Yes             |
| Oracle DB Healthcheck                 | `ora_db_healthcheck.yml`              | Yes             |
| Oracle Full Maintenance Window        | `ora_sap_start_stop_lifecycle.yml`    | Yes             |
| Oracle DB Patching                    | `oracle_db_patching_playbook.yml`     | Yes             |
| Oracle DB Patch Rollback              | `oracle_db_patch_rollback.yml`        | Yes             |

All templates use a **common inventory** scoped per environment (`dev`, `qa`, `prod`) and are configured with:

- **Credentials:** Machine credential for `SA-JX2-ERP-SAPAWX` SSH key
- **Verbosity:** Standard (1) recommended for normal runs; Verbose (3) for troubleshooting
- **Forks:** 20 (matches `ansible.cfg` default)
- **Privilege escalation:** Enabled (`become: sudo`)

---

## 3. Kernel Upgrade — Prerequisites & Survey Setup

### 3.1 Before Triggering the Job

The following must be completed **before** launching the Kernel Upgrade job template in AWX. The job will fail at the pre-flight stage if any of these are missing.

#### Step 1 — Stage the Kernel SAR Files on Target Hosts

The SAP Basis team must upload the kernel SAR files to the staging directory on all target hosts:

```
/erpsoftware/sapops/media/kernelupg/<kernel_version>/
```

- `<kernel_version>` must match the directory name **exactly** as it will be entered in AWX (e.g. `785_64_linuxx86_64`).
- The directory must be accessible by the `SA-JX2-ERP-SAPAWX` service account (or `<sid>adm` via sudo).
- All required SAR files must be present before the job is launched.

**Example staging paths:**

| Kernel Version String     | Full Staging Path                                                          |
|---------------------------|----------------------------------------------------------------------------|
| `785_64_linuxx86_64`      | `/erpsoftware/sapops/media/kernelupg/785_64_linuxx86_64/`                 |
| `790_64_linuxx86_64`      | `/erpsoftware/sapops/media/kernelupg/790_64_linuxx86_64/`                 |

#### Step 2 — Add the New Kernel Version to the AWX Survey

> **This step is mandatory.** If the folder was created in Step 1 but the AWX survey is not updated, the kernel version will not appear in the dropdown and the job cannot be triggered with that version.

1. In AWX, navigate to **Templates → SAP Kernel Upgrade → Survey**.
2. Find the survey question for **Kernel Version** (`kernel_version` variable).
3. Add the new folder name (e.g. `790_64_linuxx86_64`) to the **dropdown / multiple choice** answer list.
4. Save the survey.

---

### 3.2 Survey Configuration — Kernel Upgrade

| Survey Question          | Variable Name     | Type              | Notes                                                        |
|--------------------------|-------------------|-------------------|--------------------------------------------------------------|
| Target Platform          | `target_platform` | Multiple Choice   | Fixed values: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam` |
| Target Environment       | `target_env`      | Multiple Choice   | Fixed values: `dev`, `qa`, `prod`                            |
| Target SID               | `target_sid`      | Text              | Free-text — operator types the 3-character SID (uppercase, e.g. `DLM`). The playbook validates the computed inventory group exists before proceeding. |
| Kernel Version           | `kernel_version`  | Multiple Choice   | **Dynamic** — must be updated each time a new kernel folder is staged |

**Sample `kernel_version` dropdown values (update as needed):**

```
785_64_linuxx86_64
790_64_linuxx86_64
```

> **Naming convention:** The `kernel_version` value must be the **exact folder name** under `/erpsoftware/sapops/media/kernelupg/`. Do not include trailing slashes or path prefixes.

---

### 3.3 Kernel Upgrade — End-to-End Checklist

```
 1. SAP Basis team has received and staged the kernel SAR files on all target hosts
        Path: /erpsoftware/sapops/media/kernelupg/<kernel_version>/
 2. The new kernel_version string has been added to the AWX survey dropdown
 3. A change ticket has been raised (sap_lifecycle_change_ticket_required = true in prod)
 4. A pre-upgrade SAP system status check has been run and systems are GREEN
 5. Pacemaker cluster is healthy (no active fencing or maintenance mode already set)
 6. AWX job template credential and inventory are pointing to the correct environment
```

---

## 4. Start / Stop Lifecycle — Prerequisites & Survey Setup

### 4.1 Before Triggering the Job

The Start / Stop job has no filesystem staging requirements. Prerequisites are primarily access and state checks:

```
 1. SSH connectivity from AWX to all target hosts is verified
 2. For STOP: confirm no active user sessions or batch jobs (coordinate with app team)
 3. For START: confirm DB hosts are available and cluster is in a healthy state
 4. A change ticket has been raised for production runs
```

### 4.2 Survey Configuration — Start / Stop Lifecycle

| Survey Question     | Variable Name      | Type            | Notes                                                                      |
|---------------------|--------------------|-----------------|----------------------------------------------------------------------------|
| Target Platform     | `target_platform`  | Multiple Choice | Fixed: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam`                |
| Target Environment  | `target_env`       | Multiple Choice | Fixed: `dev`, `qa`, `prod`                                                 |
| Target SID          | `target_sid`       | Text            | Free-text — operator types the 3-character SID (uppercase, e.g. `DLM`). The playbook validates the group before executing. |
| Operation           | `target_operation` | Multiple Choice | Fixed: `start`, `stop`                                                     |

> **Note on `target_sid`:** The survey uses a free-text field (not a dropdown) because the SID count makes a long dropdown impractical and AWX surveys have no filter/search capability. Input is case-insensitive — the playbook normalises to lowercase internally when constructing inventory group names. The validation play in `sap_start_stop_lifecycle.yml` asserts the computed group exists in inventory before any host is contacted; an invalid SID entry fails fast with a clear error rather than silently targeting the wrong hosts.

---

## 5. Status Check — Prerequisites & Survey Setup

### 5.1 Before Triggering the Job

```
 1. Pre-check script exists on all target hosts:
        /erpsoftware/sapops/scripts/ZLVM_Prechecks.sh
 2. Script is executable by the SA-JX2-ERP-SAPAWX service account (via sudo)
```

### 5.2 Survey Configuration — Status Check

| Survey Question     | Variable Name     | Type            | Notes                                            |
|---------------------|-------------------|-----------------|--------------------------------------------------|
| Target Platform     | `target_platform` | Multiple Choice | Fixed: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam` |
| Target Environment  | `target_env`      | Multiple Choice | Fixed: `dev`, `qa`, `prod`                       |
| Target SID          | `target_sid`      | Text            | Free-text — operator types the 3-character SID (uppercase, e.g. `DLM`) |

> **Note:** The status check skips Oracle DB hosts automatically. No survey option is needed to control this — it is handled by the playbook based on inventory `sap_db_type` host variable.

---

## 6. Oracle DB — Prerequisites & Survey Setup

### 6.1 Before Triggering Oracle Jobs

Both Oracle job templates require the following to be in place before launching:

```
 1. Oracle DB and listener are running and reachable from AWX execution nodes
 2. OEM connectivity is verified (oem_blackout role must be able to reach the OEM server)
 3. If targeting a Data Guard pair: both PRIMARY and STANDBY hosts are listed in inventory
       with sap_db_role = PRIMARY / STANDBY respectively
 4. A change ticket has been raised for production runs
```

### 6.2 Survey Configuration — Oracle DB Healthcheck

| Survey Question | Variable Name  | Type | Notes                                                        |
|-----------------|----------------|------|--------------------------------------------------------------|
| Target Hosts    | `target_hosts` | Text | Hostname or inventory group name — **no implicit default**. Pass a specific host (e.g. `prdsap-db02`) or a group name (e.g. `sap_lama_prod_plm_db`). |

> **Safety:** The playbook will refuse to run if `target_hosts` is empty or `none`. This is a deliberate guard — there is no fallback to `all`. If you intend to target every Oracle host, pass the appropriate group name explicitly.

### 6.3 Survey Configuration — Oracle Full Maintenance Window

| Survey Question  | Variable Name    | Type            | Notes                                                                           |
|------------------|------------------|-----------------|---------------------------------------------------------------------------------|
| Target Platform  | `target_platform`| Multiple Choice | Fixed: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam`                     |
| Target Environment | `target_env`   | Multiple Choice | Fixed: `dev`, `qa`, `prod`                                                      |
| Target SID       | `target_sid`     | Text            | Free-text 3-character SID. Used to construct `target_hosts` group automatically.|
| DB Action        | `db_action`      | Multiple Choice | Fixed: `start`, `stop`                                                          |
| Blackout Name    | `blackout_name`  | Text            | Optional OEM blackout label (e.g. `PLM_maintenance_20260708`). Defaults to auto-generated if omitted. |

**What this job template does:**

1. Raises an OEM blackout (suppresses monitoring alerts)
2. Stops the Oracle DB and listener
3. Starts the Oracle DB and listener (role-aware: PRIMARY opens fully / STANDBY mounts for Data Guard)
4. Runs a Data Guard health check to confirm sync state
5. Clears the OEM blackout only after the health check passes

> This template encapsulates a **full maintenance window** cycle. It is not a simple start-or-stop — it always performs both a stop and a start as a controlled sequence. For standalone health checks without any DB restart, use the **Oracle DB Healthcheck** template instead.

---

## 7. Oracle DB Patching — Prerequisites & Survey Setup

### 7.1 Before Triggering Oracle Patching Jobs

Oracle out-of-place patching runs as **three separate job template executions**, one per `patching_step`. Each phase must complete successfully before the next is launched. SAP downtime only occurs during the `run_catsbp` phase.

#### Step 1 — Stage the Oracle Patch Media on Target DB Hosts

The SAP Basis team must upload all Oracle patch media to the staging directory on all target Oracle DB hosts:

```
/backup/stage/<oracle_patch_version>/
  ├── SOFTWARE/LINUX_X86_64/db_home/    # Base release image
  ├── SBP/OPATCH/                       # OPatch update
  ├── SBP/GIRU/                         # Gold Image Release Update
  ├── RUNINSTALLER/SAP/                 # SAP RUNINSTALLER wrapper
  └── <version>_FIX_CONTROL/           # FIX_CONTROL SQL (required for precheck)
```

- `<oracle_patch_version>` must match the version string entered in the AWX survey exactly (e.g. `19.21.0.0`).
- The FIX_CONTROL SQL file is required for the `precheck` phase. Staging is rejected if it is absent.

#### Step 2 — Raise a Change Ticket

`change_number` is a required survey field for all three patching phases and the rollback. Raise the change ticket before launching the first phase.

#### Step 3 — Confirm Flash Recovery Area (for `run_catsbp` phase only)

The `run_catsbp` phase creates a **guaranteed flashback restore point** before any dictionary changes. The database must be in `ARCHIVELOG` mode with a configured `db_recovery_file_dest`. The precheck will validate this, but verify manually if in doubt. To skip the restore point: add `-e oracle_create_restore_point=false` as an extra variable.

```
Checklist before run_catsbp:
 1. precheck phase completed successfully on all DB hosts
 2. install_gold_image phase completed successfully on all DB hosts
 3. Change ticket raised and approved
 4. DB is in ARCHIVELOG mode with FRA configured (required for restore point)
 5. Downtime window confirmed with application team
```

### 7.2 Survey Configuration — Oracle DB Patching

| Survey Question        | Variable Name           | Type            | Notes                                                                   |
|------------------------|-------------------------|-----------------|-------------------------------------------------------------------------|
| Target Platform        | `target_platform`       | Multiple Choice | Fixed: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam`             |
| Target Environment     | `target_env`            | Multiple Choice | Fixed: `dev`, `qa`, `prod`                                              |
| Target SID             | `target_sid`            | Text            | Free-text 3-character SID; playbook asserts the host group exists       |
| Oracle Patch Version   | `oracle_patch_version`  | Multiple Choice | **Dynamic** — add each new version (e.g. `19.21.0.0`) as media is staged |
| Change Number          | `change_number`         | Text            | Change management record (e.g. `CHG0012345`)                            |
| Patching Step          | `patching_step`         | Multiple Choice | Fixed: `precheck`, `install_gold_image`, `run_catsbp`                   |

> **Important:** Three separate job template executions are required per patch cycle — one for each `patching_step`. Do not skip phases. The `install_gold_image` phase is online (no downtime); `run_catsbp` causes SAP downtime.

### 7.3 Survey Configuration — Oracle DB Patch Rollback

| Survey Question           | Variable Name              | Type  | Notes                                                                |
|---------------------------|----------------------------|-------|----------------------------------------------------------------------|
| Target Platform           | `target_platform`          | Multiple Choice | Fixed: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam` |
| Target Environment        | `target_env`               | Multiple Choice | Fixed: `dev`, `qa`, `prod`                                  |
| Target SID                | `target_sid`               | Text  | Free-text 3-character SID                                            |
| Oracle Patch Version      | `oracle_patch_version`     | Text  | Version being rolled back **from** (e.g. `19.21.0.0`)               |
| Change Number             | `change_number`            | Text  | Change management record for the rollback                            |
| Rollback Confirmation     | `oracle_rollback_confirm`  | Multiple Choice | Must be set to `true` — explicit safety gate; job aborts without it |

> **Safety:** The rollback playbook will not proceed without `oracle_rollback_confirm=true`. This is intentional — the rollback switches the database `ORACLE_HOME` and causes SAP downtime. If SAP is already down from a failed patch run, add `oracle_rollback_manage_sap=false` as an extra variable to skip the stop/start cycle.

### 7.4 Adding a New Oracle Patch Version to the Survey

**Trigger:** New Oracle patch media (e.g. `19.22.0.0`) has been staged on DB hosts.

1. Go to **AWX → Templates → Oracle DB Patching → Survey → Edit**.
2. Find the question for `oracle_patch_version`.
3. Add the new version string (e.g. `19.22.0.0`) to the Multiple Choice options.
4. Save and verify it appears in the dropdown on launch.

---

## 8. Common AWX Prerequisites (All Jobs)

These must be in place for **any** job template to run successfully.

### 8.1 AWX Credentials

| Credential Type    | Purpose                                      | Expected Value             |
|--------------------|----------------------------------------------|----------------------------|
| Machine credential | SSH key for the `SA-JX2-ERP-SAPAWX` service account on managed hosts | RSA/ED25519 private key   |

### 8.2 AWX Inventory

Each job template must be linked to the correct **AWX Inventory** for the target environment:

| Environment | Inventory Source                  |
|-------------|-----------------------------------|
| `dev`       | `inventories/dev/hosts.yml`       |
| `qa`        | `inventories/qa/hosts.yml`        |
| `prod`      | `inventories/prod/hosts.yml`      |

> **Important:** The AWX inventory must be synced from the repository before running any job. If hosts have been added or removed from the SAP landscape, update `hosts.yml` and re-sync the inventory in AWX first.

### 8.3 AWX Project

The AWX Project must point to the `sap_operations` repository (correct branch: `main` for production runs, `development` for testing). The project must be synced before launching a job if recent changes have been merged.

### 8.4 Network & SSH

- AWX execution nodes must have SSH access (port 22) to all SAP hosts listed in the inventories.
- SSH host key checking is disabled in `ansible.cfg` — no manual host key acceptance is needed.

---

## 9. Survey Field Reference

Quick reference for all survey variables across all job templates.

| Variable                  | Used In                                     | Type            | Notes                                                                                        |
|---------------------------|---------------------------------------------|-----------------|----------------------------------------------------------------------------------------------|
| `target_platform`         | All SAP templates                           | Multiple Choice | Update when a new platform is onboarded. Current values: `lama`, `mercury`, `stf`, `galaxy`, `consumer_latam` |
| `target_env`              | All SAP templates                           | Multiple Choice | Update when a new environment is added (unlikely)                                            |
| `target_sid`              | SAP templates (Kernel, Start/Stop, Status, Oracle Patching) | **Text** | Free-text 3-char SID — no dropdown maintenance needed. Input validated by playbook before execution. |
| `target_operation`        | Start/Stop only                             | Multiple Choice | Never changes — values are fixed (`start`, `stop`)                                           |
| `kernel_version`          | Kernel Upgrade only                         | Multiple Choice | Update **every time** a new kernel folder is staged on hosts                                 |
| `target_hosts`            | Oracle Healthcheck                          | Text            | Hostname or group name — always explicit, never defaults to `all`                            |
| `db_action`               | Oracle Full Maintenance Window              | Multiple Choice | Fixed: `start`, `stop`                                                                       |
| `blackout_name`           | Oracle Full Maintenance Window              | Text (optional) | OEM blackout label; auto-generated if omitted                                                |
| `oracle_patch_version`    | Oracle DB Patching / Patch Rollback         | Multiple Choice / Text | Update when new patch media is staged. Free-text on rollback (version being rolled back from) |
| `patching_step`           | Oracle DB Patching                          | Multiple Choice | Fixed: `precheck`, `install_gold_image`, `run_catsbp`                                        |
| `change_number`           | Oracle DB Patching / Patch Rollback         | Text            | Change management record — required                                                          |
| `oracle_rollback_confirm` | Oracle DB Patch Rollback                    | Multiple Choice | Must be `true` — explicit safety gate                                                        |

---

## 10. Maintenance Procedures for Surveys

### 10.1 Adding a New Kernel Version to the Survey

**Trigger:** SAP Basis team has uploaded a new kernel (e.g. `790_64_linuxx86_64`) to `/erpsoftware/sapops/media/kernelupg/` on all target hosts.

**Steps:**

1. Go to **AWX → Templates → SAP Kernel Upgrade**.
2. Click **Survey** tab → **Edit**.
3. Find the question with variable `kernel_version`.
4. In the **Answer** / **Multiple Choice Options** field, add the new version string on a new line:
   ```
   790_64_linuxx86_64
   ```
5. Click **Save**.
6. Verify the new value appears in the dropdown when you click **Launch** on the job template.

> The new folder name must match **exactly** what was created on the filesystem. A mismatch will cause the playbook's pre-flight staging check to fail.

---

### 10.2 Onboarding a New SAP SID

**Trigger:** A new SAP system (e.g. SID `ERP`) is being added to the automation scope.

**Steps:**

1. Add the new system to `inventories/<env>/hosts.yml` with correct host variables (`sap_component_type`, `sap_host_role`, `sap_sid`, `sap_db_type`, etc.).
2. Add an entry for the new system in `vars/sap_system_catalog.yml`.

   > **What is `sap_system_catalog.yml`?** This file lives in `vars/` — it is **not** an inventory file and is **not** configured as an AWX inventory source. It is a supplementary registry that records every managed SAP system in a structured, machine-readable format. Its purpose is to maintain a single source of truth for system metadata (platform, environment, SID, DB type, criticality) that is independent of any specific environment's inventory.
   >
   > **Do I need to add the new SID here?** Yes. The catalog is the first place to register a new system. It is used for onboarding documentation, input validation in playbooks, and DB-type-aware branching (Oracle vs. HANA). See [TECHNICAL_DOCUMENTATION.md § 7.1](./TECHNICAL_DOCUMENTATION.md) for the full field reference and use cases.
   >
   > **Should it be in the inventory?** No. The catalog belongs in `vars/`. The inventory (`inventories/<env>/hosts.yml`) remains the authoritative source for host addresses and per-host variables. Keep both in sync.

3. Sync the AWX Inventory for the affected environment.
4. Because `target_sid` is now a **free-text field** in all AWX surveys, no survey dropdown update is required. Operators simply type the new SID when launching a job. The playbook will validate the input against the inventory at runtime.
5. Test with a Status Check job before running any lifecycle operations.

---

### 10.3 Removing a Decommissioned Kernel Version

Old kernel version entries in the survey should be removed after the kernel has been deployed everywhere and the staging directory is cleaned up, to keep the dropdown clean.

1. Go to **AWX → Templates → SAP Kernel Upgrade → Survey → Edit**.
2. Remove the obsolete version string from the `kernel_version` options.
3. Save.

---

*For playbook internals, variable reference, and role architecture, see [TECHNICAL_DOCUMENTATION.md](./TECHNICAL_DOCUMENTATION.md).*  
*For operational runbooks and escalation paths, consult the SAP Basis team internal wiki.*
