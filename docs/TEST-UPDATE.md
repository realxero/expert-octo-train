# Updating an existing LFR test install on Windows

Use only the **LeonidaFirstResponder** artifact from the approved commit's successful GitHub Actions run. Check the commit and the status of the entire run before installing. The development build keeps the Test page and elevated pursuit odds. The separate Offline ZIP has different settings. Each Test update is complete. Skip intermediate builds. A push and pull request run can have different numbers for the same commit. Install only one of them. The optional **LFR-Animation-Review** artifact is a self-contained viewer for the original LFR choreography. Keep it outside VISE.

## Update

1. Exit GTA VI and wait for the LFR voice helper to close. Leave the game closed until verification finishes.
2. Extract the outer GitHub download into a fresh local folder outside VISE. Keep `Install-LFR.cmd`, `Install-LFR.py` and the unopened `LeonidaFirstResponder.zip` together. Use Python 3.9 or later. No administrator access, game download or voice download is required.
3. Run `Install-LFR.cmd` once. It uses the existing Larp More Better VISE folder under Local AppData. Check for **Installed and verified** and keep the printed backup location. If it reports **No changes made** with zero changes, all files already match.
4. Start a single-player session. Go on duty with F3 and check **Alt+O → Test**. Mark a problem with **Mark this moment in the log**. Staged scenes can change records. Use a test save.

For another VISE location, open PowerShell in the extracted folder and supply the folder containing `vise.ini`. The first command is read-only. The second performs the update.

```powershell
py -3 -I -B .\Install-LFR.py --root "D:\VISE"
py -3 -I -B .\Install-LFR.py --root "D:\VISE" --install
```

## Optional diagnostics

The outer folder also includes `lfr-doctor.py` and `LFR-Diagnostics.md`. The updater leaves both outside the game. Keep the script in a stable location for a local MCP client. The game works without that connection. The [diagnostics guide](DIAGNOSTICS.md) explains how to summarize one private log.

## What changes

The updater verifies the inner ZIP's SHA-256, manifest, target game build and file names. Use the original GitHub artifact from a trusted run. The checksum detects a mismatch between files and cannot establish the source of a downloaded installer by itself. The script checks for the game and voice helper, checks the current installation and refuses redirected destinations. It uses a verified local backup under `LFR-backups` beside the VISE folder. It checks the game again before replacing files. The entry script is replaced last. An interrupted write triggers rollback of the files already changed.

Only packaged LFR files are updated. Root-level metadata and credits go under `scripts/lfr/docs` to avoid replacing other mods' files. The updater leaves unrelated scripts, existing siren sounds, voice models and private reference recordings in place. It backs up `scripts/.data/lfr.json`, the [per-script storage file](https://github.com/letilav0/VISE/blob/v1.2.2/plugins/luau/src/storage.hpp) used for records, settings and saved looks. It does not edit that file during installation. No game files are read or copied. Keep backups, paths, local photos, logs and saves private.

## Restore

Close the game. Keep the matching three installer files together. In PowerShell in that folder, use the printed backup folder in place of the example. Include the same `--root` if you supplied it earlier.

```powershell
py -3 -I -B .\Install-LFR.py --restore "D:\LFR-backups\YOUR-BACKUP"
```

This restores the previous files and keeps your current save. To revert records and settings as well, add `--restore-save`. That option replaces the LFR save with the earlier one or removes it if no save existed at backup time. A new backup protects current progress first. If another build or a local change is detected, the restore stops. Keep the game closed if recovery is incomplete. Use the verified backup to inspect the affected files.

The updater does not install VISE, download models, remove unrelated files, launch GTA VI, or contact a server.
