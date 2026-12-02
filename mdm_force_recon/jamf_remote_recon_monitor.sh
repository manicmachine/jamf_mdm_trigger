#!/bin/zsh --no-rcs
#shellcheck shell=bash

log_file="/var/log/edu.uwec.jamf.remote.recon.monitor.log"
plist_buddy="/usr/libexec/PlistBuddy"
trigger_profile="edu.uwec.jamf.remote.recon.monitor.plist"
full_path="/Library/Managed Preferences/$trigger_profile"

log() {
    local date=$(/bin/date +%Y-%m-%dT%H:%M:%S%z)
    local log_level=${2:-INFO}
    local msg="$date | $log_level | $1"
    local log_permissions="640"

    # Check if log file is present, and if not, create it and set permissions
    [[ ! -e "$log_file" ]] && /usr/bin/touch "$log_file"
    [[ $(/usr/bin/stat -f %Lp "$log_file") != "$log_permissions" ]] && /bin/chmod 640 "$log_file"

    echo "$msg" >> "$log_file"
}

if [[ -f "$full_path" ]]; then
    # This delay is necessary because the `WatchPaths` trigger can be a bit overeager and can result in this script
    # being invoked before the profile is finished being written. This results in some values being present at runtime
    # while others are missing. This delay helps guard against that scenario.
    /bin/sleep 3
    log "$trigger_profile profile detected"
    log "Processing configured properties"

    handleRunningRecons="abort"
    randomDelaySeconds="300"

    # Check that the profile is properly formatted and then begin processing properties.
    if /usr/bin/plutil -lint -- "$full_path" > /dev/null 2>&1; then

        # Check how we should handle any currently running `jamf recon` processes.
        value=$("$plist_buddy" -c "Print :handleRunningRecons" "$full_path" 2> /dev/null)

        if [[ "$?" -eq 0 ]]; then
            case "$value" in
                abort|"")
                    handleRunningRecons="abort"
                    ;;
                kill)
                    handleRunningRecons="kill"
                    ;;
                killThenRun)
                    handleRunningRecons="killThenRun"
                    ;;
                *)
                    log "Unrecognized option, $value, provided for handleRunningRecons"
                    log "Supported options: abort, kill, killThenRun"
                    ;;
            esac

            log "handleRunningRecons set to: $handleRunningRecons"
        fi

        value=$("$plist_buddy" -c "Print :randomDelaySeconds" "$full_path" 2> /dev/null)
        if [[ "$?" -eq 0 && "$value" == <0-> ]]; then
            randomDelaySeconds="$value"
        fi

    else
        log "Profile incorrectly formatted: $(/usr/bin/plutil -lint -- "$full_path")" "ERROR"
        log "Running with default properties"
    fi

    # Kill any existing 'jamf recon' processes if requested.
    if [[ "$handleRunningRecons" =~ '^kill' ]]; then
        log "Kill existing 'jamf recon' processes requested"
        
        if /usr/bin/pkill -9 -f "jamf recon"; then
            log "Existing 'jamf recon' processes found -- SIGKILL sent"
            /bin/sleep 3
        else
            log "No existing 'jamf recon' processes found"
        fi
    fi

    if [[ "$handleRunningRecons" != "kill" ]]; then
        if [[ "$handleRunningRecons" == "abort" ]] && /usr/bin/pgrep -qf "jamf recon"; then
            log "Existing 'jamf recon' process found -- aborting"
        else
            delay=$(/usr/bin/jot -r 1 0 "$randomDelaySeconds")
            log "Running 'jamf recon' command with $delay second delay"
            
            ( trap '' HUP; /bin/sleep "$delay"; exec /usr/local/bin/jamf recon ) </dev/null >/dev/null 2>&1 &! 
        fi
    fi

    log " --- END"
fi
