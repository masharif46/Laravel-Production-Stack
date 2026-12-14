#!/usr/bin/env bash
# Sourced by install.sh only. No provisioning on source. Root-only preparation.
# shellcheck shell=bash
# Resume settings are data, not executable shell code. Only the known keys are loaded.
prep_keys=(DOMAIN TLS_EMAIL FIREWALL_ZONE SSH_PORT RUN_VALKEY_TESTS RATE_LIMIT_DRY_RUN INSTALL_CROWDSEC CROWDSEC_SHARE INSTALL_MONITORING CLOUDFLARE_AOP_CA CF_DNS_CREDENTIALS CLOUDFLARE_ONLY CLOUDFLARE_PROXY REPORT_INTERVAL_MIN SSH_ALLOW_CIDR BACKUP_ENABLED FAST_STORAGE ALLOW_HTTP_TEST AUTO_SECURITY_UPDATES DB_RUNTIME_LEAST_PRIVILEGE TIMEZONE DISABLE_ZONE_FORWARD)
prep_private() {
    [[ -d $PREP_STATE && ! -L $PREP_STATE && $(stat -c '%u:%a' "$PREP_STATE") == 0:700 ]] || fail 'Untrusted preparation directory.'
}
prep_read() {
    local f=$1
    [[ -f $f && ! -L $f && $(stat -c '%u:%a' "$f") == 0:600 ]] || fail "Missing or untrusted preparation file: $f"
    cat -- "$f"
}
prep_load() {
    local line key value k count=0
    local -A seen=()
    prep_private
    [[ $(prep_read "$PREP_STATE/release") == 1.2.3 ]] || fail 'Resume using the original v1.2.3 checkout.'
    # Verify ownership before opening the settings file.
    prep_read "$PREP_STATE/options" >/dev/null
    while IFS= read -r line; do
        [[ $line == *=* ]] || fail 'Malformed saved setting.'
        key=${line%%=*}; value=${line#*=}
        for k in "${prep_keys[@]}"; do [[ $key != "$k" ]] || break; done
        [[ $key == "$k" && ! ${seen[$key]+yes} ]] || fail 'Unknown or duplicate saved setting.'
        seen[$key]=1
        printf -v "$key" '%s' "$value"
        count=$((count+1))
    done < "$PREP_STATE/options"
    [[ $count == ${#prep_keys[@]} ]] || fail 'Incomplete saved settings.'
}
prep_save() {
    local k
    for k in "${prep_keys[@]}"; do
        [[ ${!k} != *$'\n'* && ${!k} != *$'\r'* ]] || fail 'Newlines are not supported in installer settings.'
    done
    if [[ -e $PREP_STATE || -L $PREP_STATE ]]; then
        prep_private
        [[ $(prep_read "$PREP_STATE/release") == 1.2.3 ]] || fail 'Unexpected preparation release.'
    else
        install -d -m 0700 "$PREP_STATE"
        (umask 077; printf '1.2.3\n' > "$PREP_STATE/release")
    fi
    (umask 077; for k in "${prep_keys[@]}"; do printf '%s=%s\n' "$k" "${!k}"; done > "$PREP_STATE/options.new"; mv -f -- "$PREP_STATE/options.new" "$PREP_STATE/options")
}
prep_phase() {
    (umask 077; printf '%s\n%s\n' "$1" "$(cat /proc/sys/kernel/random/boot_id)" > "$PREP_STATE/phase.new"; mv -f -- "$PREP_STATE/phase.new" "$PREP_STATE/phase")
}
prep_reboot() {
    local reason=$1 answer=''
    printf '\n%s\nNo application packages or data have been created yet.\n' "$reason"
    if [[ ${PREPARE_ONLY:-0} == 1 ]]; then
        printf 'After reboot, reconnect by SSH and run:\n  cd %q && bash preflight.sh --resume\n' "$SCRIPT_DIR"
    else
        printf 'After reboot, reconnect by SSH and run:\n  cd %q && bash install.sh --resume\n' "$SCRIPT_DIR"
    fi
    printf 'Use the provider console if SSH is unavailable.\n'
    if [[ $AUTO_REBOOT == 1 ]]; then
        systemctl reboot
    elif [[ -t 0 ]]; then
        read -r -p 'Reboot now? [y/N] ' answer || true
        if [[ $answer == [yY] || $answer == [yY][eE][sS] ]]; then systemctl reboot; fi
    fi
    printf 'Preparation paused; resume only after the required reboot.\n'
    exit 75
}
prep_selinux_config() {
    local mode=$1
    [[ -f /etc/selinux/config && ! -L /etc/selinux/config ]] || fail 'Missing SELinux config.'
    if [[ ! -e $PREP_STATE/selinux.config.original ]]; then cp -a /etc/selinux/config "$PREP_STATE/selinux.config.original"; fi
    sed -i -e '/^[[:space:]]*SELINUX=/d' -e '/^[[:space:]]*SELINUXTYPE=/d' /etc/selinux/config
    printf '\nSELINUX=%s\nSELINUXTYPE=targeted\n' "$mode" >> /etc/selinux/config
    restorecon /etc/selinux/config 2>/dev/null || true
}
# Decide the next SELinux transition before making any bootloader changes.
# Args: mode, saved phase, saved boot ID, current boot ID, relabel marker (0/1).
prep_selinux_action() {
    local mode=$1 phase=$2 previous=$3 current=$4 marker=$5
    case $phase in
        ready)
            if [[ $marker == 1 ]]; then printf 'pending-relabel\n';
            elif [[ $mode == Enforcing ]]; then printf 'ready\n';
            else printf 'prepared-host-changed\n'; fi
            return;;
        ''|enable|relabel) ;;
        *) printf 'invalid-phase\n'; return;;
    esac
    if [[ -n $phase && $previous == "$current" ]]; then printf 'wait-reboot\n'; return; fi
    case $mode in
        Disabled)
            if [[ -n $phase ]]; then printf 'disabled-after-reboot\n'; else printf 'enable\n'; fi;;
        Permissive)
            if [[ $phase != relabel ]]; then printf 'relabel\n';
            elif [[ $marker == 1 ]]; then printf 'pending-relabel\n'; else printf 'review\n'; fi;;
        Enforcing)
            if [[ $marker == 1 ]]; then printf 'pending-relabel\n';
            elif [[ $phase == enable ]]; then printf 'unexpected-enforcing\n';
            elif [[ $phase == relabel ]]; then printf 'review\n'; else printf 'ready\n'; fi;;
        *) printf 'invalid-mode\n';;
    esac
}
prepare_selinux() {
    local mode phase='' previous_boot='' now_boot records rc=0 marker=0 action boot_args
    mode=$(getenforce)
    now_boot=$(cat /proc/sys/kernel/random/boot_id)
    if [[ -e $PREP_STATE/phase || -L $PREP_STATE/phase ]]; then
        records=$(prep_read "$PREP_STATE/phase")
        phase=${records%%$'\n'*}; previous_boot=${records#*$'\n'}
        [[ $previous_boot =~ ^[a-f0-9-]{36}$ ]] || fail 'Invalid saved boot identifier.'
    fi
    if [[ -e /.autorelabel || -L /.autorelabel ]]; then marker=1; fi
    action=$(prep_selinux_action "$mode" "$phase" "$previous_boot" "$now_boot" "$marker")
    case $action in
        wait-reboot) prep_reboot 'The required SELinux reboot has not happened yet.';;
        enable)
            prep_selinux_config permissive
            grubby --update-kernel=ALL --remove-args='selinux=0 enforcing=1' --args='enforcing=0'
            prep_phase enable
            prep_reboot 'SELinux will be enabled in permissive mode on the next boot.';;
        disabled-after-reboot) fail 'SELinux is still disabled after reboot. Check bootloader/kernel parameters using the recovery console.';;
        prepared-host-changed) fail 'Previously prepared host is no longer enforcing. Investigate the change before continuing.';;
        pending-relabel) fail 'Filesystem relabel is still pending; do not install yet.';;
        unexpected-enforcing) fail 'SELinux became enforcing before the planned relabel. Inspect labels and boot configuration from the console.';;
        relabel|review|ready) ;;
        *) fail "Unexpected SELinux state: $action";;
    esac
    sestatus | grep -Eq '^Loaded policy name:[[:space:]]+targeted$' || fail 'A non-targeted SELinux policy is loaded; review manually.'
    if [[ $action == relabel ]]; then
        # RHEL requires permissive mode before a forced relabel.
        prep_selinux_config permissive
        grubby --update-kernel=ALL --remove-args='selinux=0 enforcing=1' --args='enforcing=0'
        fixfiles -F onboot
        [[ -f /.autorelabel ]] || fail 'Relabel marker was not created.'
        prep_phase relabel
        prep_reboot 'A forced filesystem relabel is scheduled. This may take time and trigger an additional reboot.'
    fi
    if [[ $action == review ]]; then
        matchpathcon -V / /etc /usr /var /etc/passwd /usr/sbin/sshd || fail 'Critical file labels do not match targeted policy. Resolve before continuing.'
        # Never silently approve AVCs or generate policy allow rules. Exit 1 with
        # the explicit no-matches message is the expected empty audit result.
        records=$(ausearch -m AVC,USER_AVC,SELINUX_ERR,USER_SELINUX_ERR -ts boot 2>&1) || rc=$?
        if [[ $rc == 1 && $records == *'no matches'* && $records != *'Error'* && $records != *'error'* ]]; then
            :
        elif [[ $rc == 0 && $SELINUX_AVC_REVIEWED == 1 ]]; then
            printf 'Proceeding after operator review of SELinux audit records.\n'
        else
            printf 'Review audit denials/errors with: ausearch -m AVC,USER_AVC,SELINUX_ERR,USER_SELINUX_ERR -ts boot\n' >&2
            fail 'Resolve audit errors/denials first. After reviewing and resolving actual policy issues, use SELINUX_AVC_REVIEWED=1 bash install.sh --resume (only for reviewed records).'
        fi
    fi
    # Do not weaken enforcement or automatically install policy exceptions.
    if [[ $mode != Enforcing ]]; then setenforce 1; fi
    [[ $(getenforce) == Enforcing ]] || fail 'Cannot establish enforcing mode.'
    # Do not rewrite a correctly prepared host's boot/config settings.
    if ! grep -qx 'SELINUX=enforcing' /etc/selinux/config || ! grep -qx 'SELINUXTYPE=targeted' /etc/selinux/config; then
        prep_selinux_config enforcing
    fi
    boot_args=$(grubby --info=ALL) || fail 'Cannot verify persistent kernel arguments.'
    if grep -Eq '^args=.*["[:space:]](selinux=0|enforcing=0)(["[:space:]]|$)' <<< "$boot_args"; then
        grubby --update-kernel=ALL --remove-args='selinux=0 enforcing=0'
    fi
    boot_args=$(grubby --info=ALL) || fail 'Cannot verify persistent kernel arguments.'
    if grep -Eq '^args=.*["[:space:]](selinux=0|enforcing=0)(["[:space:]]|$)' <<< "$boot_args"; then fail 'A kernel boot entry still disables SELinux enforcement.'; fi
    step 'SELinux is enforcing and configured for future boots'
}
prep_ssh_rule() {
    local -a cmd=("$@")
    if [[ -n $SSH_ALLOW_CIDR ]]; then
        "${cmd[@]}" --add-rich-rule="rule family=\"$ssh_family\" source address=\"$SSH_ALLOW_CIDR\" port port=\"$SSH_PORT\" protocol=\"tcp\" accept"
    elif [[ $SSH_PORT == 22 ]]; then
        "${cmd[@]}" --add-service=ssh
    else
        "${cmd[@]}" --add-port="$SSH_PORT/tcp"
    fi
}
prep_check_ssh_zone() {
    local default_zone=$1 client client_port local_ip server_port dev connection zone
    [[ -n ${SSH_CONNECTION:-} ]] || return 0
    read -r client client_port local_ip server_port <<< "$SSH_CONNECTION"
    [[ $server_port == "$SSH_PORT" ]] || fail 'SSH_PORT differs from the current SSH session port; retain access and review settings.'
    dev=$(ip -j address show | python3 -c 'import ipaddress,json,sys; a=ipaddress.ip_address(sys.argv[1].split("%")[0]); print(next((d["ifname"] for d in json.load(sys.stdin) for x in d.get("addr_info",[]) if ipaddress.ip_address(x["local"])==a),""))' "$local_ip")
    [[ -n $dev ]] || fail 'Cannot identify the SSH interface safely; use the provider console.'
    if systemctl is-active --quiet firewalld; then
        zone=$(firewall-cmd --get-zone-of-interface="$dev" 2>/dev/null || true)
        [[ $zone != 'no zone' ]] || zone=''
    else
        connection=$(nmcli -g GENERAL.CONNECTION device show "$dev") || fail 'Cannot identify SSH NetworkManager connection.'
        [[ -n $connection && $connection != -- ]] || fail 'Unmanaged SSH interface; configure the firewall from the provider console.'
        zone=$(nmcli -g connection.zone connection show "$connection") || fail 'Cannot identify SSH connection zone.'
        [[ $zone != -- ]] || zone=''
    fi
    zone=${zone:-$default_zone}
    [[ $zone == "$FIREWALL_ZONE" ]] || fail "SSH uses zone $zone, selected zone is $FIREWALL_ZONE. Review zones and use the correct FIREWALL_ZONE or console."
}
prepare_firewall() {
    local default_zone z target was_active=0
    local -a active_zones
    if systemctl is-active --quiet nftables.service || systemctl is-enabled --quiet nftables.service; then fail 'Independent nftables.service can overwrite Firewalld rules. Review it before installation.'; fi
    # Stop Cockpit before enabling a firewall that might still permit its default port.
    if systemctl cat cockpit.socket >/dev/null 2>&1; then systemctl disable --now cockpit.socket; fi
    if systemctl cat cockpit.service >/dev/null 2>&1; then systemctl stop cockpit.service; fi
    if systemctl is-active --quiet firewalld; then
        was_active=1
        default_zone=$(firewall-cmd --get-default-zone)
    else
        default_zone=$(firewall-offline-cmd --get-default-zone)
    fi
    [[ $FIREWALL_ZONE != auto ]] || FIREWALL_ZONE=$default_zone
    prep_check_ssh_zone "$default_zone"
    if ! systemctl is-active --quiet firewalld; then
        firewall-offline-cmd --get-zones | tr ' ' '\n' | grep -Fxq "$FIREWALL_ZONE" || fail 'Selected firewalld zone not found.'
        target=$(firewall-offline-cmd --zone="$FIREWALL_ZONE" --get-target)
        [[ $target != ACCEPT ]] || fail 'Selected firewall zone accepts all traffic; use a restrictive zone.'
        prep_ssh_rule firewall-offline-cmd --zone="$FIREWALL_ZONE"
        # --remove-service is a lokkit option in offline-cmd, not the zone option.
        if firewall-offline-cmd --zone="$FIREWALL_ZONE" --query-service=cockpit >/dev/null; then
            firewall-offline-cmd --zone="$FIREWALL_ZONE" --remove-service-from-zone=cockpit
        fi
    fi
    systemctl enable --now firewalld
    firewall-cmd --state
    prep_check_ssh_zone "$default_zone"
    firewall-cmd --get-zones | tr ' ' '\n' | grep -Fxq "$FIREWALL_ZONE" || fail 'Selected firewalld zone not found.'
    target=$(firewall-cmd --permanent --zone="$FIREWALL_ZONE" --get-target)
    [[ $target != ACCEPT ]] || fail 'Selected firewall zone accepts all traffic.'
    # Runtime changes plus permanent changes: avoid reloading and losing unrelated runtime rules.
    if [[ $was_active == 0 || -n $SSH_ALLOW_CIDR ]]; then
        prep_ssh_rule firewall-cmd --zone="$FIREWALL_ZONE"
        prep_ssh_rule firewall-cmd --permanent --zone="$FIREWALL_ZONE"
    else
        # Do not widen an already-running, possibly source-restricted SSH policy.
        printf 'Existing active firewall: leaving SSH access rules unchanged.\n'
    fi
    mapfile -t active_zones < <(firewall-cmd --get-active-zones | awk '/^[^[:space:]]/{print $1}')
    active_zones+=("$FIREWALL_ZONE")
    for z in "${active_zones[@]}"; do
        if firewall-cmd --zone="$z" --query-service=cockpit >/dev/null; then firewall-cmd --zone="$z" --remove-service=cockpit; fi
        if firewall-cmd --permanent --zone="$z" --query-service=cockpit >/dev/null; then firewall-cmd --permanent --zone="$z" --remove-service=cockpit; fi
    done
    if [[ $DISABLE_ZONE_FORWARD == 1 ]]; then
        if firewall-cmd --zone="$FIREWALL_ZONE" --query-forward >/dev/null; then firewall-cmd --zone="$FIREWALL_ZONE" --remove-forward; fi
        if firewall-cmd --permanent --zone="$FIREWALL_ZONE" --query-forward >/dev/null; then firewall-cmd --permanent --zone="$FIREWALL_ZONE" --remove-forward; fi
    fi
    firewall-cmd --check-config
    if ! firewall-cmd --get-active-zones | awk -v z="$FIREWALL_ZONE" '$1==z && $0 !~ /^[[:space:]]/ {found=1} END{exit !found}'; then
        [[ $(firewall-cmd --get-default-zone) == "$FIREWALL_ZONE" ]] || fail 'Selected web firewall zone is not active or default.'
    fi
    firewall-cmd --get-active-zones
    firewall-cmd --zone="$FIREWALL_ZONE" --list-all
    printf 'Existing SSH rules are preserved. Verify a second SSH session and provider firewall independently.\n'
}
prepare_backup_mount() {
    local fstab_source current_source mount_opts
    [[ -d /backup && ! -L /backup && $(stat -c %u /backup) == 0 ]] || fail 'Prepare a root-owned /backup mountpoint and an existing filesystem. No disk formatting is performed.'
    (( (8#$(stat -c %a /backup) & 0022) == 0 )) || fail '/backup is group/world writable.'
    fstab_source=$(findmnt --fstab --evaluate --mountpoint /backup -n -o SOURCE) || fail 'Configure a persistent /backup entry in /etc/fstab.'
    [[ $fstab_source == /dev/* && $fstab_source != *$'\n'* && -b $fstab_source ]] || fail 'Expected one local block filesystem for /backup in fstab.'
    if ! mountpoint -q /backup; then
        [[ -z $(find /backup -mindepth 1 -maxdepth 1 -print -quit) ]] || fail 'Unmounted /backup contains files; refusing to hide them with a mount.'
        mount /backup
    fi
    current_source=$(findmnt --mountpoint /backup -n -o SOURCE)
    [[ $(readlink -f -- "$current_source") == "$(readlink -f -- "$fstab_source")" ]] || fail 'Mounted /backup does not match its persistent fstab entry.'
    mount_opts=$(findmnt --mountpoint /backup -n -o OPTIONS)
    [[ ,$mount_opts, == *,rw,* && ,$mount_opts, != *,ro,* ]] || fail '/backup must be mounted read/write.'
}
prepare_host() {
    step 'Preparing operating system, firewall, SELinux and time synchronization'
    prep_save
    dnf -y install firewalld nftables chrony selinux-policy selinux-policy-targeted policycoreutils policycoreutils-python-utils libselinux-utils grubby audit
    prepare_firewall
    # Package updates can be repeated safely before any application state exists.
    dnf -y upgrade --refresh
    if [[ -n $TIMEZONE ]]; then
        timedatectl list-timezones | grep -Fx "$TIMEZONE" >/dev/null || fail 'Unknown TIMEZONE.'
        timedatectl set-timezone "$TIMEZONE"
    fi
    systemctl enable --now chronyd
    chronyc waitsync 15 0.5 || fail 'NTP synchronization did not complete; check outbound NTP and resume.'
    prepare_selinux
    # Cockpit may have occupied optional monitoring port 9090 before preparation.
    if [[ $INSTALL_MONITORING == 1 ]] && [[ -n $(ss -H -ltn 'sport = :9090') ]]; then fail 'TCP port 9090 still in use after disabling Cockpit.'; fi
    step 'Host preparation complete'
}
prep_finish() {
    prep_private
    if [[ -f $PREP_STATE/selinux.config.original ]]; then cp -a -- "$PREP_STATE/selinux.config.original" "$STATE/selinux.config.original"; fi
    rm -f -- "$PREP_STATE"/{release,options,options.new,phase,phase.new,selinux.config.original}
    rmdir -- "$PREP_STATE" || fail 'Unexpected files in preparation state; inspect them before proceeding.'
}
