#!/bin/zsh --no-rcs
#shellcheck shell=bash

log_file="/var/log/edu.uwec.jamf.remote.policy.monitor.log"
plist_buddy="/usr/libexec/PlistBuddy"
trigger_profile="edu.uwec.jamf.remote.policy.monitor.plist"
full_path="/Library/Managed Preferences/$trigger_profile"
supported_properties=("randomDelaySeconds" "event" "id" "forceNoRecon" "doNotRestart" "forceAppUpdates" "noInteraction")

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

    properties=("-runOnQueue")
    handleRunningPolicies="ignore"
    killTimeoutSeconds="30"
    invalidUUID="false"

    # Check that the profile is properly formatted and then begin processing properties.
    if /usr/bin/plutil -lint -- "$full_path" > /dev/null 2>&1; then
        # Check if the user provided a UUID, and if so, check if we've already processed the request.
        value=$("$plist_buddy" -c "Print :commandUUID" "$full_path" 2> /dev/null)

        if [[ "$?" -eq 0 && -n "$value" ]]; then
            if [[ ! "$value" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]; then
                log "Command UUID provided but invalid: $value" "ERROR" 
                log "Running with default properties to prevent accidental destructive actions"
                invalidUUID="true"
            else
                processing_statement="Processing command UUID: $value"
                log "Command UUID detected: $value"

                if /usr/bin/grep -qi "$processing_statement" "$log_file" ; then
                    log "Command $value has already been processed -- exiting"
                    log " --- END"
                    exit 0
                else
                    log "$processing_statement"
                fi
            fi
        fi

        # Check how we should handle any currently running `jamf policy` processes.
        value=$("$plist_buddy" -c "Print :handleRunningPolicies" "$full_path" 2> /dev/null)

        if [[ "$?" -eq 0 ]]; then
            case "$value" in
                abort)
                    handleRunningPolicies="abort"
                    ;;
                ignore|"")
                    ;;
                kill)
                    handleRunningPolicies="kill"
                    ;;
                killThenRun)
                    handleRunningPolicies="killThenRun"
                    ;;
                *)
                    log "Unrecognized option, $value, provided for handleRunningPolicies"
                    log "Supported options: abort, ignore, kill, killThenRun"
                    ;;
            esac

            log "handleRunningPolicies set to: $handleRunningPolicies"

            value=$("$plist_buddy" -c "Print :killTimeoutSeconds" "$full_path" 2> /dev/null)

            # Check that killTimeoutSeconds is configured and a positive integer.
            if [[ "$?" -eq 0 && "$value" == <1-> ]]; then
                killTimeoutSeconds="$value"
            fi
        fi

        # Process provided properties.
        if [[ "$invalidUUID" == "false" ]]; then
            for property in "${supported_properties[@]}"; do
                value=$("$plist_buddy" -c "Print :$property" "$full_path" 2> /dev/null)

                if [[ "$?" -eq 0 ]]; then
                    # Exclude empty strings, 'false' settings, and non-positive integers.
                    if [[ -z "$value" || "$value" == "false" || "$value" =~ '^-[1-9]|^0' ]]; then
                        continue
                    fi

                    # Properties set to true are flags and don't require a value to be included.
                    properties+=("-$property")
                    if [[ "$value" != "true" ]]; then
                        properties+=("$value")
                    fi
                fi
            done
        fi

    else
        log "Profile incorrectly formatted: $(/usr/bin/plutil -lint -- "$full_path")" "ERROR"
        log "Running with default properties"
    fi

    # Kill any existing 'jamf policy' processes if requested.
    if [[ "$handleRunningPolicies" =~ '^kill' ]]; then
        log "Kill existing 'jamf policy' processes requested"
        
        # pkill attempts to terminate processes gracefully (SIGTERM) by default. Here we'll 
        # attempt to allow these processes to shut down themselves. However, if they are 
        # still running when the timeout is reached, SIGKILL will be sent to forcefully end 
        # the processes.
        if /usr/bin/pkill -f "jamf policy"; then
            log "Existing 'jamf policy' processes found -- SIGTERM sent"
            log "Waiting up to $killTimeoutSeconds seconds for processes to gracefully exit"

            # SECONDS is a zsh built-in timer for how long a script has been running.
            deadline=$(( SECONDS + killTimeoutSeconds ))
            while /usr/bin/pgrep -qf "jamf policy" && (( SECONDS < deadline )); do
                /bin/sleep 1
            done

            if /usr/bin/pgrep -qf "jamf policy"; then
                log "Timeout exceeded, sending SIGKILL"
                /usr/bin/pkill -9 -f "jamf policy"
                /bin/sleep 3
            fi
        else
            log "No existing 'jamf policy' processes found"
        fi
    fi

    if [[ "$handleRunningPolicies" != "kill" ]]; then
        if [[ "$handleRunningPolicies" == "abort" ]] && /usr/bin/pgrep -qf "jamf policy"; then
            log "Existing 'jamf policy' process found -- aborting"
        else
            log "Queueing 'jamf policy ${properties[*]}' command"
            /usr/local/bin/jamf policy "${properties[@]}"
        fi
    fi

    log " --- END"
fi
