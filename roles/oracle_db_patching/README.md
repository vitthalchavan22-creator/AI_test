# oracle_db_patching

Oracle database patching for SAP landscapes: prechecks, out-of-place Gold Image
installation, SBP post-install (`sapbundle/catsbp` + `datapatch`), post-patch
validation and rollback.

Driven by `playbooks/oracle_db_patching_playbook.yml` (three phases selected
with `patching_step`) and `playbooks/oracle_db_patch_rollback.yml`.

## Out-of-place model

```
/oracle/<SID>/19            <- current home, never modified
/oracle/<SID>/19.21.0.0     <- new home built by install_gold_image.yml
```

`oracle_run_catsbp.yml` switches the instance into the new home; the old home
stays on disk and is the rollback target. A rollback is therefore a *home
switch plus a datapatch pass*, not a restore from backup.

## Phases

| `patching_step` | Task file | Downtime | What happens |
| --- | --- | --- | --- |
| `precheck` | `db_precheck.yml` | no | runs on **both** roles: dotfiles, free space, encryption-wallet check (`db_wallet.yml`), summary. **Primary only:** `db_healthcheck` and the instance/registry/invalid-object/patch-history SQL |
| `install_gold_image` | `install_gold_image.yml` | no | `RUNINSTALLER` with `-applyRU`, `root.sh`, completion marker |
| `run_catsbp` | `oracle_run_catsbp.yml` | **yes** | softlink (dr first) → stop → oratab → OOP config + wallet copy → start (primary) → oradism + `sapbundle/catsbp` → `datapatch` → restart (primary OPEN / dr MOUNT) → `utlrp` → verify → marker → stop, hand off to `sap_start.yml` |
| — | `db_postcheck.yml` | no | version/registry/sqlpatch/invalid-object assertions, listener check, healthcheck |
| — | `rollback_home.yml` | **yes** | switch back to the previous home + `datapatch` + verify + retire marker |

Supporting task files: `prepare_logdir.yml`, `wait_instance_down.yml`
(shared by the catsbp and rollback phases), `shutdown_db.yml` (shared by the
catsbp shutdown and the final stop), `db_wallet.yml` (encryption-wallet check,
both roles).

## Idempotency

| Marker | Written by | Effect on re-run |
| --- | --- | --- |
| `<ORACLE_HOME>/goldimageFinished.dat` | `install_gold_image.yml` | install skipped |
| `<ORACLE_HOME>/catsbpFinished_<version>.dat` | `oracle_run_catsbp.yml` | **entire catsbp phase skipped, no downtime** |

The catsbp marker is written **last**, only after the listener is up and
registered, and it records `previous_home` — which is how `rollback_home.yml`
knows where to go back to. `rollback_home.yml` retires the marker
(`.rolledback-<timestamp>`) so the patch can be retried.

Override with `-e oracle_catsbp_force=true`.

## Variables

Only `sap_sid` comes from inventory (the patching playbook also sets it from
`target_sid`). Everything below is a role default.

### Layout

| Variable | Default | Notes |
| --- | --- | --- |
| `oracle_base_path` | `/oracle/{{ sap_sid \| upper }}` | |
| `oracle_target_home` | `{{ oracle_base_path }}/{{ oracle_patch_version }}` | the OOP target home |
| `oracle_home_dir` | *(unset)* | set to override `oracle_target_home` |
| `oracle_version_dir` | `19` | version subdir used when rendering `~oracle/.dbenv*` |
| `oracle_tns_admin` | `<home>/network/admin` | |

### Identity

| Variable | Default |
| --- | --- |
| `oracle_user` | `oracle` |
| `oracle_dba_group` | `dba` |
| `oracle_listener_name` | `LISTENER` |
| `oracle_nls_lang` | `AMERICAN_AMERICA.UTF8` |

### CATSBP phase

| Variable | Default | Notes |
| --- | --- | --- |
| `oracle_catsbp_run_driver` / `_run_datapatch` / `_run_utlrp` | `true` | step toggles (primary only) |
| `oracle_catsbp_driver` | `<NEW_HOME>/sapbundle/catsbp` | SAP Bundle Patch driver |
| `oracle_catsbp_incomplete_pattern` | `INCOMPLETE` | driver status that fails the play |
| `oracle_catsbp_manage_softlink` / `_softlink_dest` | `true` / `<ORACLE_BASE>/19` | step 1 softlink, dr hosts first |
| `oracle_catsbp_oop_copy_wallet` | `true` | copy the TDE wallet into the new home |
| `oracle_catsbp_final_stop` | `true` | step 12 stop before `sap_start.yml` |
| `oracle_catsbp_startup_mode` | `normal` | `normal`/`open` emit a bare `STARTUP`; `STARTUP NORMAL` is not valid SQL\*Plus syntax |
| `oracle_catsbp_shutdown_mode` | `immediate` | |
| `oracle_catsbp_manage_listener` | `true` | |
| `oracle_catsbp_update_oratab` | `true` | repoint `/etc/oratab` (runs as root) |
| `oracle_catsbp_oop_copy_config` | `true` | copy `init*.ora`, `spfile*.ora`, `orapw*`, `network/admin/*.ora` into the new home |
| `oracle_catsbp_update_dotenv` | `true` | re-render `~oracle/.dbenv*` against the new home |
| `oracle_catsbp_verify_running_home` | `true` | assert the running PMON binary comes from the new home |
| `oracle_invalid_objects_fail` | `false` | invalid objects are **reported, never fatal** - the DBA recompiles by hand. Set `true` to restore the assertion |
| `oracle_catsbp_max_invalid_objects` | `0` | only consulted when `oracle_invalid_objects_fail` is true |
| `oracle_catsbp_force` | `false` | ignore the completion marker |
| _(no rescue)_ | - | a failure aborts the run and leaves the DB as it is - no recovery attempt, no retry |
| timeouts | 1800–7200 s | `_shutdown_`, `_startup_`, `_script_`, `_datapatch_`, `_utlrp_timeout` |

### Invalid-object baseline

`db_precheck.yml` writes the pre-patch count to
`oracle_invalid_baseline_file`; `read_invalid_baseline.yml` turns it into

```
oracle_invalid_effective_max = max(baseline + allowed_increase,
                                   oracle_catsbp_max_invalid_objects)
```

so the catsbp and postcheck steps can report *"did patching make it worse?"*
rather than *"is this database perfect?"*.

Since `oracle_invalid_objects_fail` defaults to `false`, this count is
**informational**: both phases print the current count, the baseline and the
delta, and point at the spool file containing the breakdown by owner and
object type. Nothing fails on it. The baseline is still worth capturing - it
turns "37 invalid objects" into "no change since before the patch".

| Variable | Default |
| --- | --- |
| `oracle_use_invalid_baseline` | `true` |
| `oracle_invalid_baseline_file` | `{{ oracle_patch_log_dir }}/invalid_objects_baseline_<SID>.txt` |
| `oracle_invalid_allowed_increase` | `0` |

No baseline file (e.g. the precheck was never run) falls back to
`oracle_catsbp_max_invalid_objects`, i.e. the previous behaviour.

### Gold Image media

| Variable | Default |
| --- | --- |
| `oracle_stage_root` | `/oracle/stage` |
| `oracle_stage_software` / `_sbp_opatch` / `_sbp_giru` / `_runinstaller` | derived from `oracle_stage_root` |
| `oracle_runinstaller_bin` | `{{ oracle_stage_runinstaller }}/SAP/RUNINSTALLER` |
| `oracle_base_image_dir` / `oracle_base_image_zip` | `.../LINUX_X86_64/db_home` / `LINUX.X64_193000_db_home.zip` |
| `oracle_cv_assume_distid` | `OL8` — **set to OL9 before patching on a newer release** |
| `oracle_osgroup_dba` / `_oper` / `_backupdba` | `dba` / `oper` / `oper` |
| `oracle_goldimage_ignore_prereq_warnings` | `true` — hides real CVU findings; test with `false` in non-prod |
| `oracle_goldimage_create_link` | `false` |
| `oracle_goldimage_timeout` | `5400` (async ceiling) |

The media is stat-checked before the installer runs, so a staging mistake fails
in seconds naming the missing file instead of inside a 90-minute async shell.

### Rollback

| Variable | Default | Notes |
| --- | --- | --- |
| `oracle_rollback_confirm` | `false` | **must** be passed as `-e oracle_rollback_confirm=true` |
| `oracle_rollback_target_home` | *(unset)* | override the `previous_home` read from the marker |
| `oracle_rollback_run_datapatch` | `true` | rolls the SBP/RU SQL back out of the dictionary |
| `oracle_rollback_run_utlrp` | `true` | |
| `oracle_rollback_update_dotenv` | `true` | |
| `oracle_rollback_keep_marker_backup` | `true` | rename rather than delete the marker |

**No ORACLE_HOME is ever deleted.** After a rollback both homes remain on disk:
the previous one is live again, the patched one sits idle. Removing the idle
home is a deliberate manual step, and the rollback summary prints both paths.

### Logging

| Variable | Default |
| --- | --- |
| `oracle_patch_log_dir` | `{{ oracle_base_path }}/patch_logs` |
| `oracle_patch_fetch_logs` | `true` |
| `oracle_patch_fetch_dest` | `{{ lookup('env','PWD') }}/patch_logs` |

Logs written on the host: `catsbp_*`, `datapatch_*`, `utlrp_*`,
`catsbp_verify_*`, `db_postcheck_*`, `rollback_*`, plus an append-only
`patch_history.log` audit trail.

## Tags

`always` (validation) · `precheck` · `install_gold_image` · `run_catsbp` ·
`postcheck` · `rollback`

## Resiliency

`oracle_run_catsbp.yml` runs inside `block/always` only — there is **no
`rescue`**. A failure aborts the play immediately and leaves the database
exactly as it is (plain Ansible behaviour): no best-effort restart, no
automatic retry. `always` still cleans up the rendered SQL, captures and
fetches the logs, and prints the phase summary. No completion marker is
written, so a corrected re-run repeats the phase from the beginning.
`rollback_home.yml` keeps its own `rescue` block.

Verification is role-aware. On a **primary** it asserts `DB_STATUS` is
`OPEN`/`READ WRITE`, zero invalid registry components, zero non-`SUCCESS`
`dba_registry_sqlpatch` rows, and that the running binary really is the new
home (`readlink /proc/<pmon>/exe`). On a **dr/standby** it asserts the instance
reached `MOUNTED` (or `READ ONLY [WITH APPLY]`) and reports Data Guard
apply/transport lag; the `dba_registry`, `dba_registry_sqlpatch` and
invalid-object checks are never rendered into its SQL, because a mounted
standby cannot read those views.

## Requirements

* Ansible core ≥ 2.14, run from the repository root so `ansible.cfg`
  (`roles_path`) applies
* `become` to `oracle` and to `root` (oratab edit, `root.sh`)
* `python3` on the DB hosts
* Patch media staged at `patching_stage_dir`; `/oracle/stage/{SOFTWARE,SBP,RUNINSTALLER}`
  for the Gold Image install

## Known limitations

1. `--check` on `run_catsbp` and rollback reports the plan and changes
   nothing rather than simulating the phase; use `patching_step=precheck` for
   real pre-flight validation.
2. Single-instance / non-CDB assumed by default. RAC is not handled (no
   `srvctl`, no per-node sequencing beyond `serial: 1`).
3. `df -Pk` is used for free space rather than `ansible_mounts`, because the
   plays gather only the `min,env` fact subsets.
