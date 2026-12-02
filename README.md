# Jamf MDM Trigger

Remotely trigger/kill `jamf policy` or `jamf recon` on managed Macs using MDM commands, without waiting for the next scheduled Jamf check-in.

## Purpose

The Jamf binary normally checks in on a fixed schedule, so a policy or inventory update you need right now can sit waiting. MDM commands, on the other hand, are pushed to devices through APNs almost immediately.

This project uses that difference. A small launch daemon on each Mac watches `/Library/Managed Preferences`. When you scope a configuration profile with one of this project's preference domains to a computer, macOS writes that profile's settings to disk. The daemon sees the change and runs a shell script, which reads the profile's settings and runs `jamf policy` or `jamf recon`.

This lets you:

- Force a check-in, or run a specific policy by ID or custom event, on demand.
- Force an inventory update (recon) on demand.
- Clear stalled `jamf policy` or `jamf recon` processes (for example, a hung extension attribute) and optionally run again.

| Component | Preference domain | Script | Log file |
| --- | --- | --- | --- |
| [Policy monitor](mdm_force_checkin) | `edu.uwec.jamf.remote.policy.monitor` | `jamf_remote_policy_monitor.sh` | `/var/log/edu.uwec.jamf.remote.policy.monitor.log` |
| [Recon monitor](mdm_force_recon) | `edu.uwec.jamf.remote.recon.monitor` | `jamf_remote_recon_monitor.sh` | `/var/log/edu.uwec.jamf.remote.recon.monitor.log` |

Each component includes a JSON schema (`.json`) for Jamf Pro's **Application & Custom Settings** payload and an example configuration profile (`.mobileconfig`).

## Supported keys

### Policy monitor: `edu.uwec.jamf.remote.policy.monitor`

Schema: [edu.uwec.jamf.remote.policy.monitor.json](mdm_force_checkin/edu.uwec.jamf.remote.policy.monitor.json)

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `commandUUID` | String | *(empty)* | Optional unique ID for this request, used to prevent the same command from running more than once. If empty, the policy runs again every time Managed Preferences change (whenever any profile is installed or removed) until this profile is unscoped. If the value isn't a valid UUID, the script only applies `handleRunningPolicies` and then runs a default `jamf policy`, so destructive options aren't repeated. Admins can quickly create one by running `uuidgen` in Terminal. |
| `handleRunningPolicies` | String | `ignore` | What to do with `jamf policy` processes that are already running. `abort`: exit if one is running. `ignore`: leave them and queue this command. `kill`: kill them and exit, ignoring all other settings. `killThenRun`: kill them, then run as configured. |
| `killTimeoutSeconds` | Integer | `30` | Seconds to wait for a process to exit gracefully before sending `SIGKILL`. Only used with `kill` or `killThenRun`. |
| `randomDelaySeconds` | Integer | `0` | Maximum random delay before running, like `jamf policy -randomDelaySeconds`. Spreads out server load across large deployments. `0` turns it off. |
| `event` | String | *(empty)* | Custom event to run, like `jamf policy -event`. If `id` is also set, `id` wins. |
| `id` | Integer | `0` | Policy ID to run, like `jamf policy -id`. `0` turns it off. If neither `id` nor `event` is set, a standard check-in runs. |
| `forceNoRecon` | Boolean | `false` | Skips the inventory update even if the policy is set to submit one, like `jamf policy -forceNoRecon`. |
| `doNotRestart` | Boolean | `false` | Prevents a restart even if the policy is set to restart the computer. |
| `forceAppUpdates` | Boolean | `false` | Tries to update the jamf binary and other apps even if they already match the Jamf Pro version. |
| `noInteraction` | Boolean | `false` | Hides all user interaction messages. |

### Recon monitor: `edu.uwec.jamf.remote.recon.monitor`

Schema: [edu.uwec.jamf.remote.recon.monitor.json](mdm_force_recon/edu.uwec.jamf.remote.recon.monitor.json)

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `handleRunningRecons` | String | `abort` | What to do with `jamf recon` processes that are already running. `abort`: exit if one is running. `kill`: kill them and exit, ignoring all other settings. `killThenRun`: kill them, then run a new recon. |
| `randomDelaySeconds` | Integer | `300` | Maximum random delay before running. Spreads out server load across large deployments. `0` runs immediately. |

## ⚠️ Devices may ignore the request when busy

> [!IMPORTANT]
> Delivery of the configuration profile depends on the device accepting MDM commands. If a Mac is in a **"device is busy"** state, it answers MDM commands with `NotNow` and doesn't process them. In that case the profile isn't installed, so `jamf policy` or `jamf recon` doesn't run until the device starts accepting MDM commands again.
>
> This framework makes delivery faster, but it can't guarantee it. Check the profile's status in Jamf Pro, or check the log file on the device, to confirm the command ran.

## Installation

Each component needs two pieces on every Mac you want to trigger:

1. The **launch daemon** (`.plist`) in `/Library/LaunchDaemons/`
2. The **shell script** (`.sh`) in `/Library/UWEC/`, which is where the launch daemon's `ProgramArguments` expects it

You can install them either way below.

### Option 1: Deploy the launch daemons and scripts yourself

Deploy the files with your own package, Jamf policy, or script:

| File | Install location | Owner | Mode |
| --- | --- | --- | --- |
| `mdm_force_checkin/edu.uwec.jamf.remote.policy.monitor.plist` | `/Library/LaunchDaemons/` | `root:wheel` | `644` |
| `mdm_force_checkin/jamf_remote_policy_monitor.sh` | `/Library/UWEC/` | `root:wheel` | `700` |
| `mdm_force_recon/edu.uwec.jamf.remote.recon.monitor.plist` | `/Library/LaunchDaemons/` | `root:wheel` | `644` |
| `mdm_force_recon/jamf_remote_recon_monitor.sh` | `/Library/UWEC/` | `root:wheel` | `700` |

Then load each daemon:

```bash
sudo launchctl bootstrap system /Library/LaunchDaemons/edu.uwec.jamf.remote.policy.monitor.plist
```

```bash
sudo launchctl bootstrap system /Library/LaunchDaemons/edu.uwec.jamf.remote.recon.monitor.plist
```

### Option 2: Use the included installers

The [Installers](Installers) folder has packages ready to deploy:

- `jamf_remote_policy_monitor_v1.0.pkg`
- `jamf_remote_recon_monitor_v1.0.pkg`

Upload them to Jamf Pro and deploy them with a policy, or install them by hand.

> [!NOTE]
> Packages downloaded from GitHub may be quarantined by Gatekeeper. If a package won't open or upload, remove the quarantine attribute first:
>
> ```bash
> xattr -d com.apple.quarantine /path/to/*.pkg
> ```

## Usage

1. In Jamf Pro, go to **Computers > Configuration Profiles** and create a new profile.
2. Add an **Application & Custom Settings** payload, choose **External Applications > Add > Custom Schema**, and enter the preference domain (for example, `edu.uwec.jamf.remote.policy.monitor`).
3. Upload the matching `.json` schema, then set the keys you want.
4. Scope the profile to the target computers. When a Mac installs it, the daemon runs the script.
5. Unscope the profile when you're done.

You can also start from the example `.mobileconfig` file in each component's folder.

> [!WARNING]
> A monitor can run more than once if any other profile is installed or removed while the trigger profile is still in place.
>
> For policies that are destructive or must run only once, set the `commandUUID` key. Policy Monitor skips any UUID it has already processed. To generate one, run `uuidgen` in Terminal.

## Logs

Each script writes to its own log file in `/var/log/`

### Policy Monitor
`/var/log/edu.uwec.jamf.remote.policy.monitor.log`
```
2026-11-19T11:45:08-0600 | INFO | edu.uwec.jamf.remote.policy.monitor profile detected
2026-11-19T11:45:08-0600 | INFO | Processing configured policy properties
2026-11-19T11:45:08-0600 | INFO | handleRunningPolicies set to: ignore
2026-11-19T11:45:08-0600 | INFO | Queueing 'jamf policy -runOnQueue -id 7281 -doNotRestart' command
2026-11-19T11:45:09-0600 | INFO |  --- END
```

### Recon Monitor
`/var/log/edu.uwec.jamf.remote.recon.monitor.log`

```
2026-12-01T14:49:15-0600 | INFO | edu.uwec.jamf.remote.recon.monitor.plist profile detected
2026-12-01T14:49:15-0600 | INFO | Processing configured properties
2026-12-01T14:49:15-0600 | INFO | handleRunningRecons set to: abort
2026-12-01T14:49:15-0600 | INFO | Running 'jamf recon' command with 53 second delay
2026-12-01T14:49:15-0600 | INFO |  --- END
```
